import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_logger.dart';
import '../../core/platform/unity_bridge.dart';
import '../../core/platform/unity_host_protocol.dart';
import '../../core/platform/unity_ingress_message.dart';
import '../../core/platform/unity_message.dart';
import 'unity_availability_send_pump.dart';
import 'unity_device_availability_publisher.dart';
import 'unity_device_bridge.dart';

enum UnityCommunicationFault { startupUnknown, deliveryUnknown, relayUnknown }

/// Observes startup, submission and relay independently under the original
/// operation identity. Native relay proves invocation, not Unity consumption.
final class UnityCommunicationCoordinator {
  UnityCommunicationCoordinator({
    required this.bridge,
    required UnityStateSubmit submit,
    required this.nowMs,
    this.onFault,
    Duration? ackTimeout,
    Duration? relayTimeout,
  }) : relayTimeout = relayTimeout ?? bridge.timeouts.relay {
    if (this.relayTimeout.inMilliseconds <= 0)
      throw ArgumentError('Invalid relay timeout');
    pump = UnityAvailabilitySendPump(
      publisher: bridge.availabilityPublisher,
      submit: submit,
      nowMs: nowMs,
      ackTimeout: ackTimeout ?? bridge.timeouts.ack,
      dispatch: bridge.dispatchAsyncEvent,
      onSubmitted: _submitted,
      onQueued: _queued,
      onDeliveryUnknown: (_) => _fail(UnityCommunicationFault.deliveryUnknown),
    );
  }

  final UnityDeviceBridge bridge;
  final int Function() nowMs;
  final Duration relayTimeout;
  final void Function(UnityCommunicationFault fault)? onFault;
  void Function(UnityCommunicationFault fault)? _hostLifecycleFault;
  bool Function()? _hostRecoveryRequested;
  late final UnityAvailabilitySendPump pump;
  UnityDeviceOperationIdentity? _operation;
  String? _entryId;
  int? _hostToken;
  int _closeGeneration = 0;
  int? _startupDeadline;
  Timer? _startupTimer;
  bool _hostReady = false;
  bool _hostPresented = false;
  int _hostStateRevision = -1;
  void Function(UnityDeviceOperationIdentity, bool)? _hostPresentationHandler;
  void Function(UnityHostEvent)? _hostEndedHandler;
  void Function(UnityHostEvent)? _runtimeLostHandler;
  bool _initialClosed = false;
  int? _closedRelayRevision;
  bool _failed = false;
  bool _recovering = false;
  bool _suspended = false;
  bool _entryCompleted = false;
  int? _recoveryDeadline;
  bool _automaticRecoveryExhausted = false;
  bool _foregroundObserved = false;
  bool _hostUnavailableAfterFault = false;
  // Bounded by token, so an early state for a different host cannot replace
  // the matching state before the handshake establishes its token.
  final Map<int, (UnityHostEvent, int)> _earlyHosts = {};
  UnityHostStateEnvelope? _target;
  int? _phaseFirstAttemptId;
  bool _targetEnabled = false;
  int? _queuedAt;
  int? _readyAt;
  int? _relayDeadline;
  Timer? _relayTimer;
  bool _relayCompleted = false;
  int? _earlyRelayRevision;
  final StreamController<void> _readinessChanges =
      StreamController<void>.broadcast(sync: true);

  UnityCommunicationFault? fault;
  bool get initialClosed => _initialClosed;
  int get closedSyncGeneration => _closeGeneration;
  String? get entryOperationId => _entryId;
  int? get hostVisitToken => _hostToken;
  int? get relayDeadlineMs => _relayDeadline;
  /// Captured at scene registration; later phase completion cannot extend it.
  int? get activeObservationDeadlineMs {
    if (_failed) return null;
    final deadlines = <int>[
      if (!_hostReady && (!_entryCompleted || _recovering) && _startupDeadline != null) _startupDeadline!,
      if (pump.earliestCurrentAckDeadlineMs != null) pump.earliestCurrentAckDeadlineMs!,
      if (!_relayCompleted && _relayDeadline != null) _relayDeadline!,
    ];
    if (deadlines.isEmpty) return null;
    return deadlines.reduce((a, b) => a < b ? a : b);
  }
  bool get isRecovering => _recovering;
  bool get suspended => _suspended;
  bool get entryCompleted => _entryCompleted;
  bool markEntryCompleted(UnityDeviceVisit visit) {
    if (!_readyForVisit(visit)) return false;
    _entryCompleted = true;
    return true;
  }
  bool get hostPresented => _hostPresented;
  bool get bridgeReady => _hostReady;
  void setHostPresentationHandler(
    void Function(UnityDeviceOperationIdentity, bool)? handler,
  ) {
    _hostPresentationHandler = handler;
  }
  void setHostEndedHandler(void Function(UnityHostEvent)? handler) => _hostEndedHandler = handler;
  void setRuntimeLostHandler(void Function(UnityHostEvent)? handler) => _runtimeLostHandler = handler;

  bool _readyForVisit(UnityDeviceVisit visit) {
    final current = _operation?.visit;
    return _current() &&
        !_failed &&
        _hostPresented &&
        _hostReady &&
        _initialClosed &&
        current?.sessionGeneration == visit.sessionGeneration &&
        current?.token == visit.token;
  }
  bool isEntryReadyFor(UnityDeviceVisit visit) => _readyForVisit(visit);

  // Story data is independent of device playback/closed-sync health. Native
  // still checks the exact host and scene generation at each relay.
  bool isStoryDataRelayReadyFor(UnityDeviceVisit visit) {
    final current = _operation?.visit;
    return current?.sessionGeneration == visit.sessionGeneration &&
        current?.token == visit.token && _hostPresented && _hostReady && !_suspended;
  }

  Future<bool> waitForStoryDataRelayReady(
      UnityDeviceVisit visit, int deadlineMs, Future<void> cancelled) async {
    if (nowMs() >= deadlineMs) return false;
    if (isStoryDataRelayReadyFor(visit)) return true;
    final result = Completer<bool>();
    void check() {
      if (result.isCompleted) return;
      final current = _operation?.visit;
      if (nowMs() >= deadlineMs || (current != null &&
          (current.sessionGeneration != visit.sessionGeneration || current.token != visit.token))) {
        result.complete(false);
      } else if (isStoryDataRelayReadyFor(visit)) {
        result.complete(true);
      }
    }
    final subscription = _readinessChanges.stream.listen((_) => check());
    final timer = Timer(Duration(milliseconds: deadlineMs - nowMs()), () {
      if (!result.isCompleted) result.complete(false);
    });
    cancelled.then((_) { if (!result.isCompleted) result.complete(false); });
    check();
    try { return await result.future; } finally {
      timer.cancel();
      unawaited(subscription.cancel());
    }
  }

  /// Waits for matched host lifecycle, bridge readiness and the initial closed
  /// relay; neither show acceptance nor a raw Unity event completes it.
  Future<bool> waitForEntryReady(
    UnityDeviceVisit visit,
    int deadlineMs,
    Future<void> cancelled,
  ) async {
    if (nowMs() >= deadlineMs) return false;
    if (_readyForVisit(visit)) return true;
    final result = Completer<bool>();
    void check() {
      if (result.isCompleted) return;
      if (nowMs() >= deadlineMs ||
          _failed ||
          (_operation != null && !_current())) {
        result.complete(false);
      } else if (_readyForVisit(visit)) {
        result.complete(true);
      }
    }

    final subscription = _readinessChanges.stream.listen((_) => check());
    final timer = Timer(Duration(milliseconds: deadlineMs - nowMs()), () {
      if (!result.isCompleted) result.complete(false);
    });
    cancelled.then((_) {
      if (!result.isCompleted) result.complete(false);
    });
    check();
    try {
      return await result.future;
    } finally {
      timer.cancel();
      unawaited(subscription.cancel());
    }
  }

  void _notifyReadiness() {
    if (!_readinessChanges.isClosed) _readinessChanges.add(null);
  }

  /// The app-lifetime host lifecycle uses this to cancel the exact native
  /// entry on startup failure without waiting for the handshake Future.
  void setHostLifecycleFaultHandler(
    void Function(UnityCommunicationFault fault)? handler,
  ) {
    _hostLifecycleFault = handler;
  }

  void setHostRecoveryHandler(bool Function()? handler) {
    _hostRecoveryRequested = handler;
  }

  /// A cancelled native reservation cannot be reused by a later recovery.
  void hostReservationCancelled(UnityDeviceOperationIdentity operation) {
    if (!_failed || !identical(_operation, operation)) return;
    _hostToken = null;
    _hostReady = false;
    pump.unbindHost();
  }

  /// Called at accepted entry, before starting the native handshake.
  bool begin(UnityDeviceOperationIdentity operation) {
    if (!bridge.isCurrentOperation(operation)) return false;
    _startupTimer?.cancel();
    _relayTimer?.cancel();
    pump.unbindHost();
    _operation = operation;
    _entryId = bridge.entryOperationId;
    _hostToken = null;
    _closeGeneration++;
    _startupDeadline = bridge.startupDeadlineMs;
    _hostReady = false;
    _hostPresented = false;
    _hostStateRevision = -1;
    _initialClosed = false;
    _closedRelayRevision = null;
    _failed = false;
    _recovering = false;
    _suspended = false;
    _entryCompleted = false;
    _recoveryDeadline = null;
    _automaticRecoveryExhausted = false;
    _foregroundObserved = false;
    _hostUnavailableAfterFault = false;
    fault = null;
    _earlyHosts.clear();
    _resetRelay();
    if (_startupDeadline == null || nowMs() >= _startupDeadline!) {
      _fail(UnityCommunicationFault.startupUnknown);
      return false;
    }
    _armStartup();
    return true;
  }

  bool _current() =>
      _operation != null && bridge.isCurrentOperation(_operation!);

  bool canAdvance(UnityDeviceOperationIdentity operation) =>
      identical(_operation, operation) && _current();

  /// Before changing the story identity, settle budgets belonging to the
  /// currently active communication phase, even if their timers are delayed.
  void settleDueBeforeEntry() {
    if (_failed || !_current()) return;
    final now = nowMs();
    final startup = !_hostReady && !(_suspended && _entryCompleted && !_recovering) ? _startupDeadline : null;
    final ack = pump.earliestCurrentAckDeadlineMs;
    final relay = !_relayCompleted ? _relayDeadline : null;
    if (startup != null &&
        now >= startup &&
        (ack == null || startup <= ack) &&
        (relay == null || startup <= relay)) {
      _fail(UnityCommunicationFault.startupUnknown);
      return;
    }
    if (ack != null && now >= ack && (relay == null || ack <= relay)) {
      pump.settleDueAttempts();
      return;
    }
    if (relay != null && now >= relay) {
      _fail(UnityCommunicationFault.relayUnknown);
    }
  }

  /// Flutter next-story changes the entry operation, not the native host cycle.
  bool continueEntry(UnityDeviceOperationIdentity operation) {
    final previous = _operation;
    if (previous == null ||
        !bridge.isCurrentOperation(operation) ||
        previous.visit.sessionGeneration != operation.visit.sessionGeneration ||
        previous.visit.token != operation.visit.token)
      return false;
    _operation = operation;
    if (!_hostReady && !_failed) _armStartup();
    if (_relayTimer != null) {
      _relayTimer?.cancel();
      _relayTimer = null;
      _startRelayObservation();
    }
    if (!_failed) deviceReadyChanged();
    return true;
  }

  void _armStartup() {
    final operation = _operation;
    final deadline = _startupDeadline;
    if (operation == null || deadline == null) return;
    final remaining = deadline - nowMs();
    _startupTimer?.cancel();
    if (remaining <= 0) {
      _fail(UnityCommunicationFault.startupUnknown);
      return;
    }
    _startupTimer = Timer(
      Duration(milliseconds: remaining),
      () => bridge.dispatchAsyncEvent(() {
        if (!identical(_operation, operation) ||
            _startupDeadline != deadline ||
            !_current() ||
            _hostReady ||
            _failed)
          return;
        _armStartup();
      }),
    );
  }

  bool _startupValid() {
    if (_failed || !_current()) return false;
    if (_suspended && _entryCompleted && !_recovering) return true;
    if (!_hostReady &&
        (_startupDeadline == null || nowMs() >= _startupDeadline!)) {
      _fail(UnityCommunicationFault.startupUnknown);
      return false;
    }
    return true;
  }

  /// Rechecks the original startup budget before a display side effect or
  /// confirmation; a completed host-ready phase no longer uses that budget.
  bool isStartupCurrent(UnityDeviceOperationIdentity operation) =>
      identical(_operation, operation) && _startupValid();

  bool bindHandshake(
    UnityDeviceOperationIdentity operation,
    UnityHostHandshake handshake,
  ) {
    if (!_startupValid() ||
        !identical(_operation, operation) ||
        handshake.entryOperationId != _entryId ||
        (_hostToken != null && _hostToken != handshake.hostVisitToken))
      return false;
    if (!bridge.bindHostVisit(
      visit: operation.visit,
      hostVisitToken: handshake.hostVisitToken,
    ))
      return false;
    _hostToken = handshake.hostVisitToken;
    // Native still stamps relay evidence at ingress; no evidence means no start.
    bridge.updateIngressGate(
      visit: operation.visit,
      canAcceptStart: true,
      closedSyncGeneration: _closeGeneration,
      minimumRelayRevision: 0,
    );
    if (pump.faulted) pump.recover(closedSyncGeneration: _closeGeneration);
    pump.bindHost(
      sessionGeneration: operation.visit.sessionGeneration,
      visitToken: operation.visit.token,
      hostVisitToken: handshake.hostVisitToken,
      closedSyncGeneration: _closeGeneration,
    );
    if (handshake.hostPresented != null &&
        handshake.hostStateRevision != null) {
      _handleHostEvent(
        UnityHostEvent.fromMap({
          'type': 'hostState',
          'entryOperationId': handshake.entryOperationId,
          'hostVisitToken': handshake.hostVisitToken,
          'hostPresented': handshake.hostPresented,
          'hostStateRevision': handshake.hostStateRevision,
          'canRelay': handshake.canRelay,
        }),
        receivedAtMs: nowMs(),
      );
    }
    final early = _earlyHosts[_hostToken];
    _earlyHosts.clear();
    if (early != null) {
      _handleHostEvent(early.$1, receivedAtMs: early.$2);
    }
    return true;
  }

  void startupFailed(UnityDeviceOperationIdentity operation) {
    if (identical(_operation, operation))
      _fail(UnityCommunicationFault.startupUnknown);
  }

  void handleHostEvent(UnityHostEvent event) {
    final receivedAtMs = nowMs();
    bridge.dispatchAsyncEvent(
      () => _handleHostEvent(event, receivedAtMs: receivedAtMs),
    );
  }

  void _handleHostEvent(UnityHostEvent event, {required int receivedAtMs}) {
    if (event.type == UnityHostEventType.hostEnded) {
      _hostEndedHandler?.call(event);
      return;
    }
    if (event.type == UnityHostEventType.runtimeLost) {
      _runtimeLostHandler?.call(event);
      return;
    }
    if (!_current() || event.entryOperationId != _entryId) return;
    if (event.type == UnityHostEventType.hostState) {
      final revision = event.hostStateRevision;
      final presented = event.hostPresented;
      // An older native implementation exposes only optimistic canRelay;
      // it cannot establish current lifecycle or runtime evidence.
      if (revision == null || presented == null) return;
      if (_hostToken == null) {
        if (!_failed) {
          final previous = _earlyHosts[event.hostVisitToken];
          if (previous == null || revision > previous.$1.hostStateRevision!) {
            if (previous == null && _earlyHosts.length == 4) {
              _earlyHosts.remove(_earlyHosts.keys.first);
            }
            _earlyHosts[event.hostVisitToken] = (event, receivedAtMs);
          }
        }
        return;
      }
      if (event.hostVisitToken != _hostToken || revision <= _hostStateRevision)
        return;
      if (!_failed && !_startupValid()) return;
      _hostStateRevision = revision;
      final operation = _operation!;
      final relayReady = presented && event.canRelay == true;
      if (event.lifecycle == 'suspended') {
        _suspendHost(operation);
        _notifyReadiness();
        return;
      }
      if (event.lifecycle == 'foreground') _foregroundObserved = true;
      if (_suspended && _foregroundObserved && presented) {
        if (!_resumeHost(operation)) { _notifyReadiness(); return; }
      }
      if (_suspended) return;
      if (_failed) {
        if (!relayReady) {
          if (!presented && _hostPresented) {
            _hostPresented = false;
            _hostPresentationHandler?.call(operation, false);
          }
          _hostReady = false;
          _hostUnavailableAfterFault = true;
        } else if (_hostUnavailableAfterFault) {
          _hostUnavailableAfterFault = false;
          if (!_automaticRecoveryExhausted && _hostRecoveryRequested?.call() == true && !_failed &&
              event.entryOperationId == _entryId && event.hostVisitToken == _hostToken) {
            if (!_hostPresented) {
              _hostPresented = true;
              _hostPresentationHandler?.call(operation, true);
            }
            _hostBecameReady(receivedAtMs: receivedAtMs);
          }
        }
        _notifyReadiness();
        return;
      }
      if (_hostPresented != presented) {
        _hostPresented = presented;
        _hostPresentationHandler?.call(operation, presented);
      }
      if (relayReady) {
        _hostBecameReady(receivedAtMs: receivedAtMs);
      } else if (_hostReady) {
        _hostReady = false;
        _hostUnavailableAfterFault = true;
        _fail(UnityCommunicationFault.relayUnknown);
      }
      _notifyReadiness();
      return;
    }
    if (_failed ||
        !_startupValid() ||
        _hostToken == null ||
        event.hostVisitToken != _hostToken)
      return;
    final target = _target;
    if (target == null ||
        event.closedSyncGeneration != _closeGeneration ||
        event.availabilityRevision != target.availabilityRevision ||
        event.attemptId != target.attemptId)
      return;
    if (_relayCompleted) return;
    if (event.type == UnityHostEventType.relayFailed) {
      _fail(UnityCommunicationFault.relayUnknown);
    } else {
      _completeRelay(target.availabilityRevision);
    }
  }

  void _suspendHost(UnityDeviceOperationIdentity operation) {
    if (_suspended || !_current() || !identical(_operation, operation)) return;
    settleDueBeforeEntry();
    if (_failed) return;
    _suspended = true;
    _foregroundObserved = false;
    if (_hostPresented) {
      _hostPresented = false;
      _hostPresentationHandler?.call(operation, false);
    }
    _hostReady = false;
    _initialClosed = false;
    _closedRelayRevision = null;
    pump.suspendHost();
    bridge.forceClose(operation, receivedAtMs: nowMs());
    if (!_entryCompleted || _recovering) _armStartup();
  }

  bool _resumeHost(UnityDeviceOperationIdentity operation) {
    if (!_suspended || !_current() || _hostToken == null) return false;
    settleDueBeforeEntry();
    if (_failed) return false;
    final previousDeadline = _startupDeadline;
    if (!_entryCompleted && (previousDeadline == null || nowMs() >= previousDeadline)) {
      _fail(UnityCommunicationFault.startupUnknown);
      return false;
    }
    final host = _hostToken!;
    if (_entryCompleted) {
      _recoveryDeadline ??= nowMs() + bridge.timeouts.startup.inMilliseconds;
      if (nowMs() >= _recoveryDeadline!) {
        _fail(UnityCommunicationFault.startupUnknown);
        return false;
      }
    }
    if (!bridge.restartHandshake(operation, newEntryId: false,
        deadlineMs: _entryCompleted ? _recoveryDeadline : previousDeadline)) return false;
    _startupDeadline = bridge.startupDeadlineMs;
    if (!bridge.bindHostVisit(visit: operation.visit, hostVisitToken: host)) return false;
    _suspended = false;
    _recovering = _entryCompleted;
    _closeGeneration++;
    if (_relayCompleted) {
      _resetRelay();
    } else if (_relayDeadline != null) {
      // Keep the original observation deadline when the new close phase
      // replaces an unfinished relay. Changing generation must not cancel it.
      final deadline = _relayDeadline!;
      _relayTimer?.cancel();
      _relayTimer = Timer(Duration(milliseconds: deadline - nowMs()), () {
        bridge.dispatchAsyncEvent(() {
          if (_current() && !_failed && _relayDeadline == deadline && nowMs() >= deadline) {
            _fail(UnityCommunicationFault.relayUnknown);
          }
        });
      });
    }
    bridge.updateIngressGate(visit: operation.visit, canAcceptStart: false,
      closedSyncGeneration: _closeGeneration, minimumRelayRevision: 0);
    bridge.recordResync(operation.visit);
    pump.recover(closedSyncGeneration: _closeGeneration);
    pump.bindHost(sessionGeneration: operation.visit.sessionGeneration,
      visitToken: operation.visit.token, hostVisitToken: host,
      closedSyncGeneration: _closeGeneration);
    _armStartup();
    return true;
  }

  /// Native ingress can carry a lost completion notification's proof.
  void observeIngress(UnityIngressMessage ingress) =>
      bridge.dispatchAsyncEvent(() => _observeIngress(ingress));

  void _observeIngress(UnityIngressMessage ingress) {
    final evidence = ingress.nativeEvidence;
    final target = _target;
    if (!_startupValid() ||
        evidence == null ||
        target == null ||
        evidence.hostVisitToken != _hostToken ||
        evidence.closedSyncGeneration != _closeGeneration ||
        evidence.relayedRevision != target.availabilityRevision)
      return;
    _completeRelay(evidence.relayedRevision!);
  }

  /// Preserve the native receive boundary: proof is reduced before its message.
  void receive(UnityIngressMessage ingress) {
    observeIngress(ingress);
    bridge.receive(ingress);
  }

  /// F4 may install this only after its protocol and readiness prerequisites
  /// have been verified. A rejected device command is still consumed.
  bool consumeDeviceIngress(UnityIngressMessage ingress) {
    receive(ingress);
    final type = ingress.message.type;
    return type == UnityToFlutterMessages.bluetoothSignal ||
        type == UnityToFlutterMessages.bluetoothSignalEnded ||
        type == UnityToFlutterMessages.bluetoothToggle;
  }

  void _hostBecameReady({int? receivedAtMs}) {
    if (!_startupValid()) return;
    if (!_hostReady) {
      AppLogger().unityEntry(
        'host ready entry=$_entryId hostToken=$_hostToken nowMs=${nowMs()}',
      );
    }
    _hostReady = true;
    _readyAt ??= receivedAtMs ?? nowMs();
    _startupTimer?.cancel();
    _startRelayObservation();
    final earlyRelay = _earlyRelayRevision;
    _earlyRelayRevision = null;
    if (earlyRelay != null) _completeRelay(earlyRelay);
  }

  void _submitted(
    UnityAvailabilitySnapshot snapshot,
    UnityHostStateEnvelope envelope,
  ) {
    if (_failed ||
        !_current() ||
        envelope.hostVisitToken != _hostToken ||
        envelope.closedSyncGeneration != _closeGeneration)
      return;
    if (_relayCompleted) {
      _queuedAt = null;
      _relayDeadline = null;
      _relayTimer?.cancel();
      _relayTimer = null;
      _phaseFirstAttemptId = null;
    }
    _phaseFirstAttemptId ??= envelope.attemptId;
    if (_target?.availabilityRevision != envelope.availabilityRevision) {
      _earlyRelayRevision = null;
    }
    _target = envelope;
    _targetEnabled = snapshot.enabled;
    _relayCompleted = false;
    // New revisions share the existing phase and never extend its deadline.
  }

  void _queued(
    UnityAvailabilitySnapshot snapshot,
    UnityHostStateEnvelope envelope,
  ) {
    if (_failed ||
        !_current() ||
        envelope.hostVisitToken != _hostToken ||
        envelope.closedSyncGeneration != _closeGeneration ||
        _target == null ||
        (_phaseFirstAttemptId != null &&
            envelope.attemptId < _phaseFirstAttemptId!) ||
        envelope.availabilityRevision > _target!.availabilityRevision)
      return;
    if (_relayCompleted) return;
    _queuedAt ??= nowMs();
    _startRelayObservation();
  }

  void _startRelayObservation() {
    if (_failed ||
        _relayCompleted ||
        _queuedAt == null ||
        _readyAt == null ||
        _target == null)
      return;
    _relayDeadline ??=
        (_queuedAt! > _readyAt! ? _queuedAt! : _readyAt!) +
        relayTimeout.inMilliseconds;
    final remaining = _relayDeadline! - nowMs();
    if (remaining <= 0) {
      _fail(UnityCommunicationFault.relayUnknown);
      return;
    }
    final operation = _operation;
    final token = _hostToken;
    final generation = _closeGeneration;
    final deadline = _relayDeadline;
    _relayTimer ??= Timer(
      Duration(milliseconds: remaining),
      () => bridge.dispatchAsyncEvent(() {
        if (!identical(_operation, operation) ||
            _hostToken != token ||
            _closeGeneration != generation ||
            _relayDeadline != deadline)
          return;
        _relayTimer = null;
        _startRelayObservation();
      }),
    );
  }

  void _completeRelay(int revision) {
    if (_relayCompleted) return;
    if (!_startupValid() ||
        _relayDeadline != null && nowMs() >= _relayDeadline!) {
      if (!_failed && _relayDeadline != null && nowMs() >= _relayDeadline!) {
        _fail(UnityCommunicationFault.relayUnknown);
      }
      return;
    }
    if (!_hostReady) {
      _earlyRelayRevision = revision;
      return;
    }
    if (_failed) return;
    _relayCompleted = true;
    if (_recovering) { fault = null; _recoveryDeadline = null; }
    _recovering = false;
    _relayTimer?.cancel();
    _relayTimer = null;
    if (!_initialClosed && !_targetEnabled) {
      _initialClosed = true;
      _closedRelayRevision = revision;
      bridge.updateIngressGate(
        visit: _operation!.visit,
        canAcceptStart: true,
        closedSyncGeneration: _closeGeneration,
        minimumRelayRevision: revision,
      );
      deviceReadyChanged();
    }
    _notifyReadiness();
  }

  /// A9 calls this after ready changes; the completed relay is not replayed.
  void deviceReadyChanged() {
    if (!_failed && _initialClosed && _current()) {
      bridge.consumeEntryIntent(
        operation: _operation!,
        hostVisitToken: _hostToken!,
        closedSyncGeneration: _closeGeneration,
        relayedRevision: _closedRelayRevision!,
      );
    }
  }

  void _resetRelay() {
    _relayTimer?.cancel();
    _relayTimer = null;
    _target = null;
    _earlyRelayRevision = null;
    _phaseFirstAttemptId = null;
    _queuedAt = null;
    _readyAt = null;
    _relayDeadline = null;
    _relayCompleted = false;
  }

  void _fail(UnityCommunicationFault reason) {
    if (_failed || !_current()) return;
    if (_entryCompleted && _recovering) _automaticRecoveryExhausted = true;
    AppLogger().unityEntry(
      'communication failed reason=${reason.name} entry=$_entryId hostToken=$_hostToken hostReady=$_hostReady nowMs=${nowMs()} deadlineMs=$_startupDeadline',
    );
    _failed = true;
    _recovering = false;
    fault = reason;
    _startupTimer?.cancel();
    _relayTimer?.cancel();
    pump.enterFault();
    bridge.forceClose(_operation!, receivedAtMs: nowMs());
    if (reason == UnityCommunicationFault.startupUnknown && !_entryCompleted) {
      // The lifecycle cancels this native reservation. A recovery must obtain
      // a new entry identity rather than revive the cancelled host token.
      _hostToken = null;
      _hostReady = false;
      pump.unbindHost();
    }
    _hostLifecycleFault?.call(reason);
    onFault?.call(reason);
    _notifyReadiness();
  }

  /// Recovery creates a fresh close phase; old Futures retain their slots.
  bool recover(UnityDeviceOperationIdentity operation) {
    if (!_current() || !identical(operation, _operation)) return false;
    if (_recovering) return true;
    if (!_failed) return false;
    _automaticRecoveryExhausted = false;
    _foregroundObserved = false;
    final hostWasReady = _hostReady;
    _failed = false;
    _recovering = true;
    _hostUnavailableAfterFault = false;
    _initialClosed = false;
    _closedRelayRevision = null;
    _hostReady = hostWasReady;
    _closeGeneration++;
    _resetRelay();
    if (hostWasReady) _readyAt = nowMs();
    pump.unbindHost();
    if (_hostToken == null) {
      if (_hostPresented) _hostPresentationHandler?.call(operation, false);
      _hostPresented = false;
      _hostStateRevision = -1;
      _earlyHosts.clear();
    }
    if (!bridge.restartHandshake(operation, newEntryId: _hostToken == null))
      return false;
    _entryId = bridge.entryOperationId;
    _startupDeadline = bridge.startupDeadlineMs;
    final host = _hostToken;
    if (host != null) {
      if (!bridge.bindHostVisit(visit: operation.visit, hostVisitToken: host))
        return false;
      bridge.updateIngressGate(
        visit: operation.visit,
        canAcceptStart: false,
        closedSyncGeneration: _closeGeneration,
        minimumRelayRevision: 0,
      );
    }
    bridge.recordResync(operation.visit);
    if (!hostWasReady) _armStartup();
    pump.recover(closedSyncGeneration: _closeGeneration);
    if (host != null) {
      pump.bindHost(
        sessionGeneration: operation.visit.sessionGeneration,
        visitToken: operation.visit.token,
        hostVisitToken: host,
        closedSyncGeneration: _closeGeneration,
      );
    }
    return true;
  }

  void end() {
    _startupTimer?.cancel();
    _relayTimer?.cancel();
    pump.unbindHost();
    _operation = null;
    _hostPresented = false;
    _hostReady = false;
    _recovering = false;
    _suspended = false;
    _entryCompleted = false;
    _recoveryDeadline = null;
    _automaticRecoveryExhausted = false;
    _hostUnavailableAfterFault = false;
    _hostToken = null;
    _earlyHosts.clear();
    _notifyReadiness();
  }

  void dispose() {
    end();
    _readinessChanges.close();
  }
}

/// App-root owns this provider so its slots survive route and data rebuilds.
final unityDeviceCommunicationProvider =
    Provider<UnityCommunicationCoordinator>((ref) {
      final bridge = ref.read(unityDeviceBridgeProvider);
      final transport = ref.read(unityBridgeProvider);
      final coordinator = UnityCommunicationCoordinator(
        bridge: bridge,
        submit: transport.submitUnityState,
        nowMs: () => bridge.clock.elapsedMilliseconds,
      );
      final unregisterIngress = transport.setIngressConsumer(
        clock: () => bridge.clock.elapsedMilliseconds,
        consumer: coordinator.consumeDeviceIngress,
      );
      final unregisterHost = transport.setHostEventReceiver(
        coordinator.handleHostEvent,
      );
      ref.onDispose(() {
        unregisterHost();
        unregisterIngress();
        coordinator.dispose();
      });
      return coordinator;
    });
