import 'dart:async';

import '../../core/platform/unity_host_protocol.dart';
import 'unity_device_availability_publisher.dart';

typedef UnityStateSubmit = Future<UnityHostSubmissionResult> Function(UnityHostStateEnvelope envelope);
typedef UnityDeliveryFault = void Function(UnityHostStateEnvelope envelope);
void _directPumpDispatch(void Function() callback) => callback();

final class _Attempt {
  _Attempt(this.snapshot, this.envelope, this.deadlineMs);
  final UnityAvailabilitySnapshot snapshot;
  final UnityHostStateEnvelope envelope;
  final int deadlineMs;
  Timer? timer;
  bool timedOut = false;
  bool observeAfterSuspend = false;
}

/// Two application-lifetime slots and one coalesced latest pending projection.
/// A timed-out attempt owns its slot until its original Future actually ends.
final class UnityAvailabilitySendPump {
  UnityAvailabilitySendPump({required this.publisher, required this.submit,
      required this.nowMs, required this.onDeliveryUnknown,
      this.onSubmitted, this.onQueued,
      this.ackTimeout = const Duration(seconds: 2), this.dispatch = _directPumpDispatch}) {
    if (ackTimeout.inMilliseconds <= 0) throw ArgumentError('Invalid ACK timeout');
    publisher.attachSendPump(_projectionChanged);
  }

  final UnityDeviceAvailabilityPublisher publisher;
  final UnityStateSubmit submit;
  final int Function() nowMs;
  final UnityDeliveryFault onDeliveryUnknown;
  final void Function(UnityAvailabilitySnapshot snapshot, UnityHostStateEnvelope envelope)? onSubmitted;
  final void Function(UnityAvailabilitySnapshot snapshot, UnityHostStateEnvelope envelope)? onQueued;
  final Duration ackTimeout;
  final void Function(void Function()) dispatch;
  _Attempt? _ordinary;
  _Attempt? _closing;
  int _nextAttempt = 0;
  int? _hostToken;
  int? _session;
  int? _visit;
  int? _closedSync;
  bool _pending = false;
  bool _pendingClose = false;
  bool _faulted = false;
  int? _observedSession;
  int? _observedVisit;
  int? _observedHost;

  int get inFlightCount => (_ordinary == null ? 0 : 1) + (_closing == null ? 0 : 1);
  bool get hasPending => _pending;
  bool get faulted => _faulted;

  /// A relay/startup failure stops ordinary sends without releasing either slot.
  void enterFault() { _faulted = true; }

  /// A new identity never releases slots held by older host cycles.
  void bindHost({required int sessionGeneration, required int visitToken,
      required int hostVisitToken, required int closedSyncGeneration}) {
    if (sessionGeneration <= 0 || visitToken <= 0 || hostVisitToken < 0 || closedSyncGeneration < 0) {
      throw ArgumentError('Invalid host state identity');
    }
    if (_observedSession != sessionGeneration || _observedVisit != visitToken || _observedHost != hostVisitToken) {
      _observedSession = null; _observedVisit = null; _observedHost = null;
    }
    _session = sessionGeneration;
    _visit = visitToken;
    _hostToken = hostVisitToken;
    _closedSync = closedSyncGeneration;
    final latest = publisher.latest;
    if (latest != null && latest.sessionGeneration == _session && latest.visitToken == _visit &&
        publisher.publishPending) {
      _pending = true;
      _pendingClose = _requiresClose(latest);
    }
    _drain();
  }

  void unbindHost() {
    _observedSession = null; _observedVisit = null; _observedHost = null;
    _session = null;
    _visit = null;
    _hostToken = null;
    _closedSync = null;
    _pending = false;
    _pendingClose = false;
  }

  /// Stop new submissions, but retain the original ACK observations.
  void suspendHost() {
    _observedSession = _session; _observedVisit = _visit; _observedHost = _hostToken;
    for (final attempt in [_ordinary, _closing]) {
      if (attempt != null && _isCurrent(attempt)) attempt.observeAfterSuspend = true;
    }
    _session = null; _visit = null; _hostToken = null; _closedSync = null;
    _pending = false; _pendingClose = false;
  }

  /// Only an explicit recovery/resynchronization can retry after a fault.
  void recover({required int closedSyncGeneration}) {
    if (closedSyncGeneration < 0 || (_closedSync != null && closedSyncGeneration < _closedSync!)) {
      throw ArgumentError('Invalid close synchronization generation');
    }
    _closedSync = closedSyncGeneration;
    _faulted = false;
    if (publisher.latest != null) {
      _pending = true;
      _pendingClose = _requiresClose(publisher.latest!);
    }
    _drain();
  }

  void _projectionChanged() {
    final snapshot = publisher.latest;
    if (snapshot == null) return;
    if (snapshot.publishRequested ||
        (publisher.publishPending && (_ordinary != null || _closing != null || _pending))) {
      _pending = true;
    }
    if (_pending) {
      _pendingClose = !snapshot.enabled && (_pendingClose || _requiresClose(snapshot));
    }
    _drain();
  }

  bool _requiresClose(UnityAvailabilitySnapshot snapshot) => !snapshot.enabled &&
      (snapshot.reason == UnityAvailabilityReason.entry ||
       snapshot.reason == UnityAvailabilityReason.forcedClose ||
       snapshot.reason == UnityAvailabilityReason.exit ||
       !snapshot.connected || !snapshot.canAcceptStart);

  void _drain() {
    final snapshot = publisher.latest;
    if (!_pending || snapshot == null || _hostToken == null || _closedSync == null ||
        snapshot.sessionGeneration != _session || snapshot.visitToken != _visit) return;
    final close = _pendingClose && !snapshot.enabled;
    if ((_faulted && !close) || (close ? _closing != null : _ordinary != null)) return;
    final envelope = snapshot.envelope(hostVisitToken: _hostToken!,
      attemptId: ++_nextAttempt, closedSyncGeneration: _closedSync!);
    final attempt = _Attempt(snapshot, envelope, nowMs() + ackTimeout.inMilliseconds);
    if (close) { _closing = attempt; } else { _ordinary = attempt; }
    _pending = false;
    _pendingClose = false;
    attempt.timer = Timer(ackTimeout, () => dispatch(() => _timeout(attempt)));
    try {
      onSubmitted?.call(snapshot, envelope);
      submit(envelope).then((result) => dispatch(() => _complete(attempt, result)),
        onError: (Object _, StackTrace __) => dispatch(() => _complete(attempt, null)));
    } catch (_) {
      _complete(attempt, null);
    }
  }

  bool _isCurrent(_Attempt attempt) => _hostToken == attempt.envelope.hostVisitToken &&
      _session == attempt.snapshot.sessionGeneration && _visit == attempt.snapshot.visitToken &&
      _closedSync == attempt.envelope.closedSyncGeneration;
  bool _isObserved(_Attempt attempt) => _isCurrent(attempt) ||
      (attempt.observeAfterSuspend && _observedSession == attempt.snapshot.sessionGeneration &&
       _observedVisit == attempt.snapshot.visitToken && _observedHost == attempt.envelope.hostVisitToken);

  int? get earliestCurrentAckDeadlineMs {
    int? deadline;
    for (final attempt in [_ordinary, _closing]) {
      if (attempt != null && !attempt.timedOut && _isObserved(attempt) &&
          (deadline == null || attempt.deadlineMs < deadline)) {
        deadline = attempt.deadlineMs;
      }
    }
    return deadline;
  }

  /// Settle only current attempts whose absolute ACK budget has elapsed.
  void settleDueAttempts() {
    for (final attempt in [_ordinary, _closing]) {
      if (attempt != null && !attempt.timedOut && _isObserved(attempt) &&
          nowMs() >= attempt.deadlineMs) {
        _timeout(attempt);
      }
    }
  }

  void _timeout(_Attempt attempt) {
    if (attempt.timedOut ||
        (!identical(_ordinary, attempt) && !identical(_closing, attempt))) return;
    if (nowMs() < attempt.deadlineMs) {
      attempt.timer = Timer(Duration(milliseconds: attempt.deadlineMs - nowMs()),
        () => dispatch(() => _timeout(attempt)));
      return;
    }
    attempt.timedOut = true;
    if (_isObserved(attempt)) {
      _faulted = true;
      _pending = true;
      onDeliveryUnknown(attempt.envelope);
    }
  }

  void _complete(_Attempt attempt, UnityHostSubmissionResult? result) {
    if (nowMs() >= attempt.deadlineMs && !attempt.timedOut) _timeout(attempt);
    attempt.timer?.cancel();
    if (identical(_ordinary, attempt)) { _ordinary = null; }
    else if (identical(_closing, attempt)) { _closing = null; }
    else { return; }
    final matches = result != null && result.hostVisitToken == attempt.envelope.hostVisitToken &&
      result.availabilityRevision == attempt.envelope.availabilityRevision &&
      result.attemptId == attempt.envelope.attemptId;
    final queued = matches && result?.status == UnityHostSubmissionStatus.queued;
    if (!attempt.timedOut && _isCurrent(attempt)) {
      if (queued) {
        publisher.markQueued(attempt.snapshot, attempt.envelope, result!);
        onQueued?.call(attempt.snapshot, attempt.envelope);
      } else {
        _faulted = true;
        _pending = true;
        onDeliveryUnknown(attempt.envelope);
        return;
      }
    } else if (!attempt.timedOut && _isObserved(attempt) && !queued) {
      _faulted = true;
      _pending = true;
      onDeliveryUnknown(attempt.envelope);
      return;
    }
    // A late or failed completion cannot itself trigger a retry after fault.
    if (!attempt.timedOut && queued || !_isCurrent(attempt)) _drain();
  }
}
