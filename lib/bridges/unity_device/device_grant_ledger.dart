import 'dart:async';
import 'dart:collection';

import '../../features/device/application/control/device_control_actions.dart';
import '../../features/device/application/control/device_control_target.dart';
import 'story_unity_device_bridge.dart';

void _direct(void Function() callback) => callback();

enum GrantReleaseCall { notStarted, pending, completed, failed }

/// Retains the original call and deadline even after its route is removed.
final class TrackedGrantOperation {
  TrackedGrantOperation._(this._deadlineMs);
  int _deadlineMs;
  int get deadlineMs => _deadlineMs;
  bool pending = true;
  bool expired = false;
  bool failed = false;
  Timer? _timer;
}

/// Resource identity is retained independently of its playback route.
final class TrackedDeviceGrant {
  TrackedDeviceGrant._(this.visit, this.grant);
  final UnityDeviceVisit visit;
  final DeviceOutputGrant grant;
  bool routeEnded = false;
  bool cleanupRequested = false;
  bool bindingEnded = false;
  bool cleanupUnknown = false;
  int? grantObservedRevision;
  GrantReleaseCall releaseCall = GrantReleaseCall.notStarted;
  int? releaseDeadlineMs;
  Timer? _releaseTimer;
  final List<TrackedGrantOperation> operations = [];
  final Map<Object, TrackedGrantOperation> _operationsByFuture = HashMap.identity();
}

final class _SessionObservation {
  _SessionObservation(this.target);
  final DeviceSignalControlTarget target;
  final Map<DeviceOutputGrantId, TrackedDeviceGrant> grants = HashMap.identity();
  StreamSubscription<DeviceOutputControlState>? subscription;
  int generation = 0;
  Set<DeviceOutputGrantId> firstCoverage = HashSet.identity();
  bool awaitingFirst = false;
  DeviceOutputControlState? latest;
  bool observationValid = false;
  bool recoveryUsed = false;
  bool recovering = false;
  bool recoveryFailed = false;
  bool attaching = false;
  bool failedDuringAttach = false;
  bool attachFailureWasDone = false;
  bool safetyFailure = false;
  Future<void>? cancelPending;
  int? recoveryDeadlineMs;
  Timer? recoveryTimer;
  bool ended = false;
}

/// Application-lifetime cleanup ledger; no Device implementation is modified.
/// Asynchronous observations are dispatched through the caller's reducer.
final class DeviceGrantLedger {
  DeviceGrantLedger({required this.actions, required this.nowMs, required this.onChanged,
      this.dispatch = _direct, this.recoveryTimeout = const Duration(seconds: 2),
      this.releaseTimeout = const Duration(seconds: 2)}) {
    if (recoveryTimeout.inMilliseconds <= 0 || releaseTimeout.inMilliseconds <= 0) {
      throw ArgumentError('Invalid cleanup observation timeout');
    }
  }
  final DeviceControlActions actions;
  final int Function() nowMs;
  final void Function() onChanged;
  final void Function(void Function()) dispatch;
  final Duration recoveryTimeout;
  final Duration releaseTimeout;
  final Map<DeviceSignalControlTarget, _SessionObservation> _sessions = {};
  final Map<DeviceOutputGrantId, TrackedDeviceGrant> _grants = HashMap.identity();
  bool _disposed = false;

  Iterable<TrackedDeviceGrant> get grants => List.unmodifiable(_grants.values);

  bool contains(DeviceOutputGrant grant) => _find(grant) != null;

  /// Latest accepted public fact, or null while observation is unavailable.
  DeviceOutputControlState? currentState(DeviceSignalControlTarget target) {
    final session = _sessions[target];
    return session != null && !session.ended && session.observationValid ? session.latest : null;
  }

  TrackedDeviceGrant register(UnityDeviceVisit visit, DeviceOutputGrant grant) {
    if (_disposed || grant.owner != DeviceOutputOwner.story) throw StateError('Invalid grant ledger registration');
    final existing = _grants[grant.id];
    if (existing != null) {
      if (!identical(existing.grant, grant) || existing.grant.target != grant.target || existing.visit.token != visit.token ||
          existing.visit.sessionGeneration != visit.sessionGeneration) throw StateError('Grant identity collision');
      return existing;
    }
    final session = _sessions.putIfAbsent(grant.target, () => _SessionObservation(grant.target));
    final record = TrackedDeviceGrant._(visit, grant);
    if (session.ended) record.bindingEnded = true;
    session.grants[grant.id] = record;
    _grants[grant.id] = record;
    final latest = session.latest;
    if (session.observationValid && latest != null && latest.isActive(grant)) {
      record.grantObservedRevision = latest.revision;
    }
    if (!session.ended && session.subscription == null && !session.attaching &&
        !session.recovering && !session.recoveryFailed) {
      _subscribe(session, recovery: false);
    }
    _notify();
    return record;
  }

  void endRoute(DeviceOutputGrant grant) {
    final record = _find(grant);
    if (record == null) return;
    record.routeEnded = true;
    requestCleanup(grant);
  }

  /// Ends all routes owned by this visit, including confirmed and uninstalled grants.
  void endVisit(UnityDeviceVisit visit) {
    final owned = _grants.values.where((record) =>
      record.visit.sessionGeneration == visit.sessionGeneration && record.visit.token == visit.token,
    ).toList(growable: false);
    for (final record in owned) {
      endRoute(record.grant);
    }
  }

  void requestCleanup(DeviceOutputGrant grant) {
    final record = _find(grant);
    if (record == null) return;
    record.cleanupRequested = true;
    _evaluate(_sessions[grant.target]!, record);
    _notify();
  }

  TrackedGrantOperation trackOperation<T>(DeviceOutputGrant grant, Future<T> result,
      {required int deadlineMs, void Function(T result)? onResult}) {
    final record = _find(grant);
    if (record == null) throw StateError('Grant is not registered');
    final existing = record._operationsByFuture[result];
    if (existing != null) return existing;
    final operation = TrackedGrantOperation._(deadlineMs);
    record.operations.add(operation);
    record._operationsByFuture[result] = operation;
    _expireOperation(record, operation);
    unawaited(result.then<void>((value) => dispatch(() {
      _expireOperation(record, operation);
      onResult?.call(value);
      operation.pending = false;
      operation._timer?.cancel();
      _refreshResolved(record);
      _notify();
    }), onError: (Object _, StackTrace __) => dispatch(() {
      _expireOperation(record, operation);
      operation.pending = false;
      operation.failed = true;
      operation._timer?.cancel();
      record.cleanupUnknown = true;
      _notify();
    })));
    return operation;
  }

  /// Tracks the original stop budget even before Device's idle call starts.
  TrackedGrantOperation trackStopIntent(DeviceOutputGrant grant, int deadlineMs) {
    final record = _find(grant);
    if (record == null) throw StateError('Grant is not registered');
    final operation = TrackedGrantOperation._(deadlineMs);
    record.operations.add(operation);
    _expireOperation(record, operation);
    return operation;
  }

  void shortenDeadline(DeviceOutputGrant grant, TrackedGrantOperation operation, int deadlineMs) {
    final record = _find(grant);
    if (record == null || !record.operations.contains(operation) || !operation.pending ||
        deadlineMs >= operation.deadlineMs) return;
    operation._deadlineMs = deadlineMs;
    operation._timer?.cancel();
    _expireOperation(record, operation);
  }

  void finishStopIntent(DeviceOutputGrant grant, TrackedGrantOperation operation) {
    final record = _find(grant);
    if (record == null || !record.operations.contains(operation) || !operation.pending) return;
    _expireOperation(record, operation);
    operation.pending = false;
    operation._timer?.cancel();
    _refreshResolved(record);
    _notify();
  }

  void _expireOperation(TrackedDeviceGrant record, TrackedGrantOperation operation) {
    if (!operation.pending || operation.expired || _disposed) return;
    final remaining = operation.deadlineMs - nowMs();
    if (remaining > 0) {
      operation._timer?.cancel();
      operation._timer = Timer(Duration(milliseconds: remaining),
        () => dispatch(() => _expireOperation(record, operation)));
      return;
    }
    operation.expired = true;
    record.cleanupUnknown = true;
    endRoute(record.grant);
  }

  TrackedDeviceGrant? _find(DeviceOutputGrant grant) {
    final record = _grants[grant.id];
    return record != null && identical(record.grant, grant) ? record : null;
  }

  bool isIsolated(DeviceSignalControlTarget target) {
    final session = _sessions[target];
    if (session == null || session.ended) return false;
    if (session.recovering || session.recoveryFailed || session.safetyFailure) return true;
    return session.grants.values.any((record) =>
      (record.cleanupRequested && !record.bindingEnded) || record.releaseCall == GrantReleaseCall.pending ||
      record.releaseCall == GrantReleaseCall.failed ||
      (record.routeEnded && record.operations.any((operation) => operation.pending || operation.failed)));
  }

  void _subscribe(_SessionObservation session, {required bool recovery}) {
    if (_disposed || session.ended || session.subscription != null) return;
    final generation = ++session.generation;
    session.observationValid = false;
    session.awaitingFirst = true;
    session.firstCoverage = HashSet<DeviceOutputGrantId>.identity()..addAll(session.grants.keys);
    session.attaching = true;
    try {
      final subscription = actions.watchOutputState(logicalDeviceId: session.target.logicalDeviceId,
        connectionSessionId: session.target.connectionSessionId).listen(
        (state) => dispatch(() => _state(session, generation, state)),
        onError: (Object _, StackTrace __) => dispatch(() => _observationFailed(session, generation, done: false)),
        onDone: () => dispatch(() => _observationFailed(session, generation, done: true)),
      );
      session.attaching = false;
      if (generation != session.generation || session.ended || _disposed) {
        if (session.failedDuringAttach && session.attachFailureWasDone) {
          session.failedDuringAttach = false;
          _resume(session);
        } else {
          session.failedDuringAttach = false;
          _cancel(session, subscription, resume: true);
        }
      } else {
        session.subscription = subscription;
      }
    } catch (_) {
      session.attaching = false;
      _observationFailed(session, generation, done: false);
    }
  }

  bool _sameState(DeviceOutputControlState a, DeviceOutputControlState b) =>
      a.target == b.target && a.status == b.status && a.revision == b.revision &&
      a.activeOwner == b.activeOwner && identical(a.activeGrantId, b.activeGrantId) &&
      a.revocationReason == b.revocationReason;

  void _state(_SessionObservation session, int generation, DeviceOutputControlState state) {
    if (_disposed || session.ended || generation != session.generation) return;
    if (session.recovering && _recoveryExpired(session)) return;
    final previous = session.latest;
    if (state.target != session.target || state.revision < 0 ||
        previous != null && (state.revision < previous.revision ||
        state.revision == previous.revision && !_sameState(state, previous))) {
      if (session.recovering && session.awaitingFirst) _recoveryFailed(session);
      return;
    }
    final first = session.awaitingFirst;
    if (!first && previous != null && state.revision == previous.revision) return;
    session.latest = state;
    if (state.revocationReason == DeviceOutputRevocationReason.safetyStopFailed) {
      session.safetyFailure = true;
    }
    session.awaitingFirst = false;
    session.observationValid = true;
    if (session.recovering) {
      session.recovering = false;
      session.recoveryTimer?.cancel();
      session.recoveryTimer = null;
    }
    for (final record in session.grants.values.toList(growable: false)) {
      if (state.isActive(record.grant)) {
        record.grantObservedRevision = state.revision;
        if (record.routeEnded || record.bindingEnded) {
          record.cleanupRequested = true;
          record.bindingEnded = false;
        }
      } else if (_isTerminalState(state) &&
          (record.grantObservedRevision != null && state.revision > record.grantObservedRevision! ||
           first && session.firstCoverage.contains(record.grant.id))) {
        record.bindingEnded = true;
      }
      _evaluate(session, record);
      _refreshResolved(record);
    }
    session.firstCoverage.clear();
    _notify();
  }

  bool _isTerminalState(DeviceOutputControlState state) =>
      state.status == DeviceOutputControlStatus.idle ||
      state.status == DeviceOutputControlStatus.revoked ||
      state.status == DeviceOutputControlStatus.unavailable ||
      state.status == DeviceOutputControlStatus.granted;

  void _observationFailed(_SessionObservation session, int generation, {required bool done}) {
    if (_disposed || session.ended || generation != session.generation) return;
    session.generation++;
    session.observationValid = false;
    final old = session.subscription;
    session.subscription = null;
    for (final record in session.grants.values) {
      if (!record.bindingEnded) { record.cleanupUnknown = true; record.routeEnded = true; record.cleanupRequested = true; }
    }
    if (session.recovering || session.recoveryUsed) {
      session.recovering = false;
      session.recoveryFailed = true;
      session.recoveryTimer?.cancel();
      if (old != null) _cancel(session, old, resume: false);
      _notify();
      return;
    }
    session.recoveryUsed = true;
    session.recovering = true;
    session.recoveryDeadlineMs = nowMs() + recoveryTimeout.inMilliseconds;
    session.recoveryTimer = Timer(recoveryTimeout, () => dispatch(() => _recoveryExpired(session)));
    _notify();
    if (session.attaching) {
      session.failedDuringAttach = true;
      session.attachFailureWasDone = done;
    } else if (done || old == null) {
      _resume(session);
    } else {
      _cancel(session, old, resume: true);
    }
  }

  void _cancel(_SessionObservation session, StreamSubscription<DeviceOutputControlState> subscription,
      {required bool resume}) {
    final pending = Future<void>.sync(subscription.cancel);
    session.cancelPending = pending;
    unawaited(pending.then((_) => dispatch(() {
      if (identical(session.cancelPending, pending)) session.cancelPending = null;
      if (resume) _resume(session);
    }), onError: (Object _, StackTrace __) => dispatch(() {
      if (identical(session.cancelPending, pending)) session.cancelPending = null;
      if (resume) _recoveryFailed(session);
    })));
  }

  bool _recoveryExpired(_SessionObservation session) {
    if (!session.recovering || session.recoveryDeadlineMs == null) return false;
    final remaining = session.recoveryDeadlineMs! - nowMs();
    if (remaining > 0) {
      session.recoveryTimer?.cancel();
      session.recoveryTimer = Timer(Duration(milliseconds: remaining), () => dispatch(() => _recoveryExpired(session)));
      return false;
    }
    _recoveryFailed(session);
    return true;
  }

  void _recoveryFailed(_SessionObservation session) {
    if (!session.recovering) return;
    session.recovering = false;
    session.recoveryFailed = true;
    session.generation++;
    session.recoveryTimer?.cancel();
    final subscription = session.subscription;
    session.subscription = null;
    if (subscription != null) _cancel(session, subscription, resume: false);
    _notify();
  }

  void _resume(_SessionObservation session) {
    if (_disposed || session.ended || !session.recovering || _recoveryExpired(session)) return;
    _subscribe(session, recovery: true);
  }

  void _evaluate(_SessionObservation session, TrackedDeviceGrant record) {
    if (session.ended || record.bindingEnded || !record.cleanupRequested ||
        record.releaseCall != GrantReleaseCall.notStarted || !session.observationValid ||
        session.latest?.isActive(record.grant) != true) {
      if (record.cleanupRequested && !record.bindingEnded) record.cleanupUnknown = true;
      return;
    }
    record.releaseCall = GrantReleaseCall.pending;
    record.releaseDeadlineMs = nowMs() + releaseTimeout.inMilliseconds;
    record._releaseTimer = Timer(releaseTimeout, () => dispatch(() => _releaseDeadline(record)));
    unawaited(Future<void>.sync(() => actions.releaseOutput(record.grant)).then((_) => dispatch(() {
      _releaseDeadline(record);
      record.releaseCall = GrantReleaseCall.completed;
      if (record.bindingEnded) record._releaseTimer?.cancel();
      _refreshResolved(record);
      _notify();
    }), onError: (Object _, StackTrace __) => dispatch(() {
      _releaseDeadline(record);
      record.releaseCall = GrantReleaseCall.failed;
      record.cleanupUnknown = true;
      _notify();
    })));
  }

  void _refreshResolved(TrackedDeviceGrant record) {
    if (record.bindingEnded && record.releaseCall != GrantReleaseCall.pending &&
        record.releaseCall != GrantReleaseCall.failed &&
        record.operations.every((operation) => !operation.pending && !operation.failed)) {
      record.cleanupUnknown = false;
    }
  }

  void _releaseDeadline(TrackedDeviceGrant record) {
    final deadline = record.releaseDeadlineMs;
    if (deadline == null || record.releaseCall == GrantReleaseCall.completed && record.bindingEnded) return;
    final remaining = deadline - nowMs();
    if (remaining > 0) {
      record._releaseTimer?.cancel();
      record._releaseTimer = Timer(Duration(milliseconds: remaining), () => dispatch(() => _releaseDeadline(record)));
      return;
    }
    record.cleanupUnknown = true;
    _notify();
  }

  void sessionEnded(DeviceSignalControlTarget target) {
    final session = _sessions.putIfAbsent(target, () => _SessionObservation(target));
    if (session.ended) return;
    session.ended = true;
    session.generation++;
    session.recovering = false;
    session.recoveryTimer?.cancel();
    final subscription = session.subscription;
    session.subscription = null;
    if (subscription != null) _cancel(session, subscription, resume: false);
    for (final record in session.grants.values) { record.bindingEnded = true; }
    _notify();
  }

  void _notify() { if (!_disposed) onChanged(); }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final session in _sessions.values) {
      session.generation++;
      session.recoveryTimer?.cancel();
      final subscription = session.subscription;
      if (subscription != null) _cancel(session, subscription, resume: false);
      for (final record in session.grants.values) {
        record._releaseTimer?.cancel();
        for (final operation in record.operations) { operation._timer?.cancel(); }
      }
    }
  }
}
