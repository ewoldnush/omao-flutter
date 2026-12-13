import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/platform/unity_ingress_message.dart';
import '../../core/platform/unity_message.dart';
import '../../core/session/session_lifecycle.dart';
import '../../features/device/application/control/device_control_actions.dart';
import '../../features/device/application/control/device_control_target.dart';
import '../../features/device/application/connection/device_runtime_catalog.dart';
import 'story_unity_device_bridge.dart';
import 'compat/device_session_capability_adapter.dart';
import 'device_preparation_coordinator.dart';
import 'device_cleanup_tracker.dart';
import 'device_grant_ledger.dart';
import 'device_output_executor.dart';
import 'device_output_dispatch.dart';
import 'unity_ready_output.dart';
import 'unity_device_observation.dart';
import 'unity_ingress_gate.dart';
import 'unity_device_availability_publisher.dart';
import 'unity_output_binding.dart';
import 'unity_signal.dart';

export 'story_unity_device_bridge.dart';

/// Monotonic time shared by all operations in the app-level bridge.
abstract interface class UnityDeviceClock {
  int get elapsedMilliseconds;
}

final class StopwatchUnityDeviceClock implements UnityDeviceClock {
  final Stopwatch _watch = Stopwatch()..start();

  @override
  int get elapsedMilliseconds => _watch.elapsedMilliseconds;
}

final class UnityDeviceTimeouts {
  const UnityDeviceTimeouts({
    this.startup = const Duration(seconds: 30),
    this.preparation = const Duration(seconds: 10),
    this.cleanup = const Duration(seconds: 2),
    this.authorizationObservationRecovery = const Duration(seconds: 2),
    this.submit = const Duration(seconds: 2),
    this.stop = const Duration(seconds: 2),
    this.ack = const Duration(seconds: 2),
    this.relay = const Duration(seconds: 2),
  });

  final Duration startup;
  final Duration preparation;
  final Duration cleanup;
  final Duration authorizationObservationRecovery;
  final Duration submit;
  final Duration stop;
  final Duration ack;
  final Duration relay;
}

/// Captures the entry that started an operation; never infer it on completion.
final class UnityDeviceOperationIdentity {
  const UnityDeviceOperationIdentity({
    required this.visit,
    required this.entryGeneration,
  });

  final UnityDeviceVisit visit;
  final int entryGeneration;
}

enum _VisitAction { begin, shown, next, resync, end }

sealed class _BridgeEvent {
  const _BridgeEvent();
}

final class _VisitEvent extends _BridgeEvent {
  const _VisitEvent(this.action, this.visit, {this.startupDeadlineMs});
  final _VisitAction action;
  final UnityDeviceVisit visit;
  final int? startupDeadlineMs;
}

final class _NextStoryTransactionEvent extends _BridgeEvent {
  const _NextStoryTransactionEvent(this.visit, this.before, this.commit);
  final UnityDeviceVisit visit;
  final bool Function() before;
  final bool Function(UnityDeviceOperationIdentity operation) commit;
}

final class _IngressEvent extends _BridgeEvent {
  const _IngressEvent(this.ingress);
  final UnityIngressMessage ingress;
}

final class _SessionEvent extends _BridgeEvent {
  const _SessionEvent(this.snapshot);
  final SessionSnapshot snapshot;
}

final class _DeviceObservationsEvent extends _BridgeEvent {
  const _DeviceObservationsEvent(this.observations);
  final List<UnityDeviceObservation> observations;
}

final class _CleanupChangedEvent extends _BridgeEvent {
  const _CleanupChangedEvent();
}

final class _AsyncReductionEvent extends _BridgeEvent {
  const _AsyncReductionEvent(this.callback);
  final void Function() callback;
}

final class _CatalogSessionsEvent extends _BridgeEvent {
  const _CatalogSessionsEvent(this.sessions);
  final Map<String, int> sessions;
}

final class _AttachCleanupEvent extends _BridgeEvent {
  const _AttachCleanupEvent(this.tracker);
  final DeviceCleanupTracker tracker;
}

final class _HostBindingEvent extends _BridgeEvent {
  const _HostBindingEvent(this.visit, this.hostVisitToken);
  final UnityDeviceVisit visit;
  final int hostVisitToken;
}

final class _InstallBindingEvent extends _BridgeEvent {
  const _InstallBindingEvent(this.visit, this.binding, this.state);
  final UnityDeviceVisit visit;
  final UnityOutputBinding binding;
  final DeviceOutputControlState state;
}

final class _ObserveBindingEvent extends _BridgeEvent {
  const _ObserveBindingEvent(this.visit, this.grant, this.state);
  final UnityDeviceVisit visit;
  final DeviceOutputGrant grant;
  final DeviceOutputControlState state;
}

final class _ReadyInstalledEvent extends _BridgeEvent {
  const _ReadyInstalledEvent(this.identity, this.grant, this.executor, this.state, this.preparations);
  final DevicePreparationIdentity identity;
  final DeviceOutputGrant grant;
  final DeviceOutputExecutor executor;
  final DeviceOutputControlState state;
  final DevicePreparationCoordinator preparations;
}

final class _ReadyLostEvent extends _BridgeEvent {
  const _ReadyLostEvent(this.identity, this.grant);
  final DevicePreparationIdentity identity;
  final DeviceOutputGrant grant;
}

final class _ForceCloseEvent extends _BridgeEvent {
  const _ForceCloseEvent(this.operation, this.receivedAtMs);
  final UnityDeviceOperationIdentity operation;
  final int receivedAtMs;
}

final class _RestartHandshakeEvent extends _BridgeEvent {
  const _RestartHandshakeEvent(this.operation, this.newEntryId, this.deadlineMs);
  final UnityDeviceOperationIdentity operation;
  final bool newEntryId;
  final int? deadlineMs;
}

final class _GateUpdateEvent extends _BridgeEvent {
  const _GateUpdateEvent(this.visit, this.canAcceptStart, this.closedSyncGeneration, this.minimumRelayRevision);
  final UnityDeviceVisit visit;
  final bool canAcceptStart;
  final int closedSyncGeneration;
  final int minimumRelayRevision;
}

final class _EntryRelayEvent extends _BridgeEvent {
  const _EntryRelayEvent(this.operation, this.hostVisitToken,
      this.closedSyncGeneration, this.relayedRevision);
  final UnityDeviceOperationIdentity operation;
  final int hostVisitToken;
  final int closedSyncGeneration;
  final int relayedRevision;
}

final class _TrackInitialEvent extends _BridgeEvent {
  const _TrackInitialEvent(this.identity, this.preparations);
  final DevicePreparationIdentity identity;
  final DevicePreparationCoordinator preparations;
}

final class _PreparationEndedEvent extends _BridgeEvent {
  const _PreparationEndedEvent(this.identity);
  final DevicePreparationIdentity identity;
}

final class _PreparationObservationEvent extends _BridgeEvent {
  const _PreparationObservationEvent(this.event, this.preparations);
  final DevicePreparationEvent event;
  final DevicePreparationCoordinator preparations;
}

typedef _ExactSession = ({String logicalDeviceId, int connectionSessionId});

final class _InitialPreparation {
  const _InitialPreparation(this.identity, this.coordinator);
  final DevicePreparationIdentity identity;
  final DevicePreparationCoordinator coordinator;
}

/// App-lifetime lifecycle skeleton; device preparation is added separately.
final class UnityDeviceBridge implements StoryUnityDeviceBridge {
  UnityDeviceBridge({
    required this.clock,
    this.timeouts = const UnityDeviceTimeouts(),
    bool Function(int generation)? isActiveSession,
    List<UnityDeviceObservation> Function()? readDeviceObservations,
    Map<String, int>? Function()? readCatalogSessions,
  }) : _isActiveSession = isActiveSession,
       _readDeviceObservations = readDeviceObservations,
       _readCatalogSessions = readCatalogSessions;

  final UnityDeviceClock clock;
  final UnityDeviceAvailabilityPublisher availabilityPublisher = UnityDeviceAvailabilityPublisher();
  final UnityDeviceTimeouts timeouts;
  final bool Function(int generation)? _isActiveSession;
  final List<UnityDeviceObservation> Function()? _readDeviceObservations;
  final Map<String, int>? Function()? _readCatalogSessions;
  bool _disposed = false;
  UnityDeviceVisit? _visit;
  UnityDeviceVisit? _latestVisit;
  int _invalidatedSessionGeneration = 0;
  int _entryGeneration = 0;
  final UnityIngressGate _gate = UnityIngressGate();
  int? _startupDeadlineMs;
  bool _shown = false;
  int _resyncGeneration = 0;
  int _hostEntryGeneration = 0;
  int _rejectedStarts = 0;
  int _invalidSignals = 0;
  int? _lastStopAtMs;
  String? _gateEntryId;
  final UnityOutputBindingRegistry _bindings = UnityOutputBindingRegistry();
  UnityOutputBindingSnapshot? _lastIngressSnapshot;
  final Map<String, UnityDeviceObservation> _deviceObservations = {};
  final Map<String, UnityReadyOutput> _readyOutputs = {};
  final Map<String, UnityOutputBinding> _activeOutputs = {};
  final Map<String, UnityReadyOutput> _compatibilityOutputs = {};
  final Map<_ExactSession, _InitialPreparation> _preparations = {};
  final Map<_ExactSession, _InitialPreparation> _pendingInitialTargets = {};
  final Set<_ExactSession> _invalidatedInitialSessions = {};
  bool _initialEligibilityOpen = false;
  int? _initialJoinGeneration;
  int _playbackGeneration = 0;
  int _reductionDepth = 0;
  void Function()? _preparationLifecycleListener;
  bool Function(UnityDeviceVisit visit)? _resyncRequestHandler;
  bool _playbackEnabled = false;
  bool _entryIntent = false;
  final Map<String, int> _catalogSessions = {};
  DeviceCleanupTracker? _cleanupTracker;
  int _cleanupRevision = 0;
  List<({String logicalDeviceId, int connectionSessionId})> _entryTargets = const [];

  UnityDeviceVisit? get visit => _visit;
  int get entryGeneration => _entryGeneration;
  String? get entryOperationId => _gateEntryId;
  int? get startupDeadlineMs => _startupDeadlineMs;
  bool get shown => _shown;
  bool get connected => _visit != null && _readyOutputs.values.any(
    (output) => output.executor.isUsable &&
        !(_cleanupTracker?.isIsolated(output.grant.target) ?? true) &&
        !(_cleanupTracker?.grantLedger.isIsolated(output.grant.target) ?? true),
  );
  bool get playbackEnabled => _playbackEnabled;
  bool get entryIntent => _entryIntent;
  int get gateGeneration => _gate.gateGeneration;
  List<UnityReadyOutput> get readyOutputs => List.unmodifiable(_readyOutputs.values);
  List<UnityOutputBinding> get activeOutputs => List.unmodifiable(_activeOutputs.values);
  List<({String logicalDeviceId, int connectionSessionId})> get pendingInitialTargets =>
      List.unmodifiable(_pendingInitialTargets.keys);
  int get resyncGeneration => _resyncGeneration;
  int get rejectedStarts => _rejectedStarts;
  int get invalidSignals => _invalidSignals;
  int get cleanupRevision => _cleanupRevision;
  int? get lastStopAtMs => _lastStopAtMs;
  UnityOutputBindingSnapshot? get lastIngressSnapshot => _lastIngressSnapshot;
  List<({String logicalDeviceId, int connectionSessionId})> get entryTargets => _entryTargets;
  List<({String logicalDeviceId, int connectionSessionId})> get connectedTargets =>
      List.unmodifiable(_deviceObservations.values.map((value) => (
        logicalDeviceId: value.logicalDeviceId,
        connectionSessionId: value.connectionSessionId,
      )));
  bool isBindingCurrent(UnityOutputBinding binding) => _bindings.contains(binding);

  /// Rechecks a captured branch without selecting a replacement target.
  bool isOutputBindingCurrent(UnityOutputBinding binding) {
    final currentVisit = _visit;
    if (currentVisit == null ||
        (_isActiveSession != null && !_isActiveSession(currentVisit.sessionGeneration)) ||
        !_bindings.contains(binding)) return false;
    final ready = _readyOutputs[binding.grant.target.key];
    if (ready == null || !identical(ready.grant.id, binding.grant.id) ||
        !_readyCurrentForIngress(ready)) return false;
    return _bindings.contains(binding);
  }

  bool _readyCurrentForIngress(UnityReadyOutput ready) {
    if (!ready.executor.isUsable || !_matches(ready.identity.visit)) return false;
    final latest = _cleanupTracker?.grantLedger.currentState(ready.grant.target);
    if (latest == null || latest.revision < ready.revision || !latest.isActive(ready.grant) ||
        (_cleanupTracker?.isIsolated(ready.grant.target) ?? true) ||
        (_cleanupTracker?.grantLedger.isIsolated(ready.grant.target) ?? true)) return false;
    if (!isPreparationCurrent(ready.identity, ready.executor.capability) ||
        !identical(_readyOutputs[ready.grant.target.key], ready) ||
        (_isActiveSession != null && !_isActiveSession(ready.identity.visit.sessionGeneration))) {
      return false;
    }
    final rechecked = _cleanupTracker?.grantLedger.currentState(ready.grant.target);
    return rechecked != null && rechecked.revision >= ready.revision &&
        rechecked.isActive(ready.grant) &&
        !(_cleanupTracker?.isIsolated(ready.grant.target) ?? true) &&
        !(_cleanupTracker?.grantLedger.isIsolated(ready.grant.target) ?? true);
  }

  /// Checks the exact session and copied capability again at confirmation.
  bool isPreparationCurrent(
    DevicePreparationIdentity identity,
    UnityDeviceCapabilitySnapshot capability,
  ) {
    if (_disposed || !_matches(identity.visit) ||
        capability.logicalDeviceId != identity.logicalDeviceId ||
        capability.connectionSessionId != identity.connectionSessionId ||
        (_isActiveSession != null && !_isActiveSession(identity.visit.sessionGeneration))) {
      return false;
    }
    final latest = _readDeviceObservations?.call();
    if (latest != null) observeDeviceChanges(latest);
    final observed = _deviceObservations[identity.logicalDeviceId];
    final current = observed?.capability;
    return observed?.connectionSessionId == identity.connectionSessionId &&
        current != null &&
        current.logicalDeviceId == capability.logicalDeviceId &&
        current.connectionSessionId == capability.connectionSessionId &&
        current.capabilityVersion == capability.capabilityVersion &&
        current.supportedChannels.length == capability.supportedChannels.length &&
        current.supportedChannels.containsAll(capability.supportedChannels);
  }

  UnityDeviceOperationIdentity? get currentOperation {
    final visit = _visit;
    return visit == null
        ? null
        : UnityDeviceOperationIdentity(
          visit: visit,
          entryGeneration: _entryGeneration,
        );
  }

  bool isCurrentOperation(UnityDeviceOperationIdentity identity) =>
      !_disposed && _matches(identity.visit) && identity.entryGeneration == _entryGeneration &&
      (_isActiveSession == null || _isActiveSession(identity.visit.sessionGeneration));

  /// The sole synchronous mutation boundary. Side effects introduced later
  /// must return here with their captured operation identity.
  bool _reduce(_BridgeEvent event) {
    if (_disposed) return false;
    final previousVisit = _visit;
    final outer = _reductionDepth++ == 0;
    try {
      if (outer && event is! _CatalogSessionsEvent) {
        final reader = _readCatalogSessions;
        final sessions = reader?.call();
        // The provider container may already be disposing before this
        // provider's own onDispose runs. Do not reduce against stale facts.
        if (reader != null && sessions == null) return false;
        if (sessions != null) _observeCatalogSessions(sessions);
      }
      final result = _reduceEvent(event);
      if (outer && result && (event is _VisitEvent || event is _NextStoryTransactionEvent || event is _SessionEvent ||
          event is _DeviceObservationsEvent)) {
        _preparationLifecycleListener?.call();
      }
      if (outer) _recordAvailability(event, previousVisit, result);
      return result;
    } finally {
      _reductionDepth--;
    }
  }

  bool _reduceEvent(_BridgeEvent event) => switch (event) {
    _VisitEvent(:final action, :final visit, :final startupDeadlineMs) => switch (action) {
      _VisitAction.begin => _beginVisit(visit, startupDeadlineMs),
      _VisitAction.shown => _confirmShown(visit),
      _VisitAction.next => _nextStory(visit),
      _VisitAction.resync => _requestResync(visit),
      _VisitAction.end => _endVisit(visit),
    },
    _NextStoryTransactionEvent(:final visit, :final before, :final commit) =>
      _nextStoryTransaction(visit, before, commit),
    _IngressEvent(:final ingress) => _receive(ingress),
    _SessionEvent(:final snapshot) => _onSessionSnapshot(snapshot),
    _DeviceObservationsEvent(:final observations) =>
      _observeDeviceChanges(observations),
    _CleanupChangedEvent() => _onCleanupChanged(),
    _AsyncReductionEvent(:final callback) => _runAsyncReduction(callback),
    _CatalogSessionsEvent(:final sessions) => _observeCatalogSessions(sessions),
    _AttachCleanupEvent(:final tracker) => _attachCleanupTracker(tracker),
    _HostBindingEvent(:final visit, :final hostVisitToken) => _bindHostVisit(
      visit: visit,
      hostVisitToken: hostVisitToken,
    ),
    _InstallBindingEvent(:final visit, :final binding, :final state) =>
      _recordConfirmedBinding(visit: visit, binding: binding, state: state),
    _ObserveBindingEvent(:final visit, :final grant, :final state) =>
      _observeBindingState(visit: visit, grant: grant, state: state),
    _ReadyInstalledEvent(:final identity, :final grant, :final executor,
        :final state, :final preparations) => _installReady(
      identity, grant, executor, state, preparations,
    ),
    _ReadyLostEvent(:final identity, :final grant) => _invalidateReady(identity, grant),
    _ForceCloseEvent(:final operation, :final receivedAtMs) =>
      _forceClose(operation, receivedAtMs),
    _RestartHandshakeEvent(:final operation, :final newEntryId, :final deadlineMs) => _restartHandshake(operation, newEntryId, deadlineMs),
    _GateUpdateEvent(:final visit, :final canAcceptStart, :final closedSyncGeneration,
        :final minimumRelayRevision) => _updateGate(visit, canAcceptStart,
      closedSyncGeneration, minimumRelayRevision),
    _EntryRelayEvent(:final operation, :final hostVisitToken,
        :final closedSyncGeneration, :final relayedRevision) => _consumeEntryIntent(
      operation, hostVisitToken, closedSyncGeneration, relayedRevision,
    ),
    _TrackInitialEvent(:final identity, :final preparations) =>
      _trackInitialPreparation(identity, preparations),
    _PreparationEndedEvent(:final identity) => _preparationEnded(identity),
    _PreparationObservationEvent(:final event, :final preparations) =>
      _observePreparationEvent(event, preparations),
  };

  /// The caller retains the original operation identity in [callback] and
  /// must recheck it before mutating state or starting another side effect.
  void dispatchAsyncEvent(void Function() callback) => _reduce(_AsyncReductionEvent(callback));

  /// Invalidates late app-lifetime callbacks after the owning provider ends.
  void dispose() { _disposed = true; }

  void setPreparationLifecycleListener(void Function()? listener) {
    _preparationLifecycleListener = listener;
  }

  bool _runAsyncReduction(void Function() callback) {
    callback();
    return true;
  }

  void _recordAvailability(_BridgeEvent event, UnityDeviceVisit? previousVisit, bool handled) {
    final owner = _visit ?? previousVisit;
    if (owner == null) return;
    final previous = availabilityPublisher.latest;
    final isExit = _visit == null;
    final isResync = event is _VisitEvent &&
        (event.action == _VisitAction.resync || event.action == _VisitAction.shown) && handled ||
        event is _IngressEvent && event.ingress.message.type == UnityToFlutterMessages.unityReady &&
        _gate.hostVisitToken != null &&
        event.ingress.nativeEvidence?.hostVisitToken == _gate.hostVisitToken;
    final isEntry = handled && (event is _NextStoryTransactionEvent ||
        event is _VisitEvent && (event.action == _VisitAction.begin || event.action == _VisitAction.next));
    final isForced = event is _ForceCloseEvent && handled ||
        previous != null && previous.enabled && !_playbackEnabled &&
        previous.gateGeneration != _gate.gateGeneration;
    final readinessChanged = previous != null &&
        (previous.connected != connected || previous.gateGeneration != _gate.gateGeneration);
    final ordinary = event is _IngressEvent && !readinessChanged &&
        (event.ingress.message.type == UnityToFlutterMessages.bluetoothSignal ||
         event.ingress.message.type == UnityToFlutterMessages.bluetoothToggle &&
           event.ingress.message.data['enabled'] == false);
    final reason = isExit ? UnityAvailabilityReason.exit :
        isForced ? UnityAvailabilityReason.forcedClose :
        isEntry ? UnityAvailabilityReason.entry :
        isResync ? UnityAvailabilityReason.resync :
        readinessChanged ? UnityAvailabilityReason.readiness :
        ordinary ? UnityAvailabilityReason.ordinaryPlayback :
        event is _GateUpdateEvent ? UnityAvailabilityReason.gate : UnityAvailabilityReason.playback;
    availabilityPublisher.record(sessionGeneration: owner.sessionGeneration, visitToken: owner.token,
      playbackGeneration: _playbackEnabled ? _playbackGeneration : null,
      connected: connected, enabled: _playbackEnabled && connected,
      gateGeneration: _gate.gateGeneration,
      canAcceptStart: connected && _gate.canAcceptStart,
      reason: reason, requestPublish: !ordinary,
      force: isEntry || isResync || isForced || isExit);
  }

  @override
  bool beginVisit(UnityDeviceVisit visit, {int? startupDeadlineMs}) =>
      _reduce(_VisitEvent(_VisitAction.begin, visit, startupDeadlineMs: startupDeadlineMs));

  bool _beginVisit(UnityDeviceVisit visit, int? startupDeadlineMs) {
    if (startupDeadlineMs != null && clock.elapsedMilliseconds >= startupDeadlineMs) {
      return false;
    }
    if (_isActiveSession != null &&
        !_isActiveSession(visit.sessionGeneration)) {
      return false;
    }
    if (_visit?.token == visit.token &&
        _visit?.sessionGeneration == visit.sessionGeneration) {
      return true;
    }
    final latest = _latestVisit;
    if (visit.sessionGeneration <= 0 ||
        visit.sessionGeneration <= _invalidatedSessionGeneration ||
        visit.token <= 0 ||
        (latest != null &&
            (visit.sessionGeneration < latest.sessionGeneration ||
                (visit.sessionGeneration == latest.sessionGeneration &&
                    visit.token <= latest.token)))) {
      return false;
    }
    final previous = _visit;
    if (previous != null) _endVisit(previous);
    _captureEntryTargets();
    _preparations.clear();
    _pendingInitialTargets.clear();
    _invalidatedInitialSessions.clear();
    _initialEligibilityOpen = true;
    _initialJoinGeneration = null;
    _bindings.clear();
    _lastIngressSnapshot = null;
    _lastStopAtMs = null;
    _visit = visit;
    _latestVisit = visit;
    _entryGeneration++;
    _entryIntent = _entryTargets.isNotEmpty;
    _playbackEnabled = false;
    _shown = false;
    _startupDeadlineMs = startupDeadlineMs ??
        clock.elapsedMilliseconds + timeouts.startup.inMilliseconds;
    _gateEntryId = _newHostEntryId(visit);
    _gate.begin(
      entryOperationId: _gateEntryId!,
      deadlineMs: _startupDeadlineMs!,
    );
    return true;
  }

  String _newHostEntryId(UnityDeviceVisit visit) =>
      '${visit.sessionGeneration}:${visit.token}:${++_hostEntryGeneration}';

  bool confirmShown(UnityDeviceVisit visit) =>
      _reduce(_VisitEvent(_VisitAction.shown, visit));

  bool _confirmShown(UnityDeviceVisit visit) {
    if (!_matches(visit)) return false;
    _shown = true;
    return true;
  }

  bool nextStory(UnityDeviceVisit visit) =>
      _reduce(_VisitEvent(_VisitAction.next, visit));

  bool nextStoryTransaction(UnityDeviceVisit visit, {required bool Function() before,
      required bool Function(UnityDeviceOperationIdentity) commit}) =>
    _reduce(_NextStoryTransactionEvent(visit, before, commit));

  bool _nextStoryTransaction(UnityDeviceVisit visit, bool Function() before,
      bool Function(UnityDeviceOperationIdentity) commit) {
    if (!_matches(visit)) return false;
    if (!before()) {
      final operation = currentOperation;
      if (operation != null) _forceClose(operation, clock.elapsedMilliseconds);
      return false;
    }
    if (!_nextStory(visit)) return false;
    final operation = currentOperation!;
    if (commit(operation)) return true;
    // A rejected commit cannot leave the old gate admitting output for a
    // story whose identity could not be synchronized.
    _forceClose(operation, clock.elapsedMilliseconds);
    return false;
  }

  bool _nextStory(UnityDeviceVisit visit) {
    if (!_matches(visit)) return false;
    final stop = _activeReadyOutputs();
    _captureEntryTargets();
    _entryGeneration++;
    _rebuildInitialTargets();
    _activeOutputs.clear();
    _bindings.clear();
    _compatibilityOutputs.clear();
    _lastIngressSnapshot = null;
    _playbackEnabled = false;
    _entryIntent = _entryTargets.isNotEmpty;
    _maybeCancelEntryIntent();
    for (final output in stop) { output.executor.requestStop(clock.elapsedMilliseconds); }
    return true;
  }

  /// A9 registers only real pending preparations, preserving their deadline.
  bool trackInitialPreparation(DevicePreparationIdentity identity,
      DevicePreparationCoordinator preparations) =>
      _reduce(_TrackInitialEvent(identity, preparations));

  bool _trackInitialPreparation(DevicePreparationIdentity identity,
      DevicePreparationCoordinator preparations) {
    if (!_matches(identity.visit) || !identical(_cleanupTracker, preparations.cleanupTracker) ||
        !preparations.isPending(identity)) return false;
    final target = (logicalDeviceId: identity.logicalDeviceId,
        connectionSessionId: identity.connectionSessionId);
    final existing = _preparations[target];
    if (existing != null && !identical(existing.identity, identity)) return false;
    final tracked = _InitialPreparation(identity, preparations);
    _preparations[target] = tracked;
    if (_initialEligibilityOpen && !_invalidatedInitialSessions.contains(target) &&
        _entryTargets.contains(target) && _initialJoinGeneration == null) {
      _pendingInitialTargets[target] = tracked;
    }
    return true;
  }

  void preparationEnded(DevicePreparationIdentity identity) =>
      _reduce(_PreparationEndedEvent(identity));

  /// Routes an exact preparation result through the same synchronous boundary
  /// as visit and device changes. A granted result still requires C5's atomic
  /// authorization observation before it can become ready.
  bool observePreparationEvent(DevicePreparationEvent event,
      DevicePreparationCoordinator preparations) =>
      _reduce(_PreparationObservationEvent(event, preparations));

  bool _observePreparationEvent(DevicePreparationEvent event,
      DevicePreparationCoordinator preparations) {
    final identity = event.identity;
    final target = (logicalDeviceId: identity.logicalDeviceId,
      connectionSessionId: identity.connectionSessionId);
    final tracked = _preparations[target];
    if (!_matches(identity.visit) || tracked == null ||
        !identical(tracked.identity, identity) ||
        !identical(tracked.coordinator, preparations)) {
      if (event is DevicePreparationResult && event.result is DeviceOutputGranted &&
          preparations.isPendingGrant(identity, (event.result as DeviceOutputGranted).grant)) {
        preparations.cancel(identity);
      }
      return false;
    }
    if (event is DevicePreparationResult && event.result is DeviceOutputGranted) {
      return preparations.isPendingGrant(identity, (event.result as DeviceOutputGranted).grant);
    }
    return _preparationEnded(identity);
  }

  bool _preparationEnded(DevicePreparationIdentity identity) {
    final target = (logicalDeviceId: identity.logicalDeviceId,
        connectionSessionId: identity.connectionSessionId);
    final tracked = _preparations[target];
    if (tracked == null || !identical(tracked.identity, identity) ||
        tracked.coordinator.isPending(identity)) return false;
    _invalidatedInitialSessions.add(target);
    if (identical(_pendingInitialTargets[target]?.identity, identity)) {
      _pendingInitialTargets.remove(target);
    }
    _maybeCancelEntryIntent();
    return true;
  }

  void _rebuildInitialTargets() {
    _pendingInitialTargets.clear();
    _initialJoinGeneration = null;
    _initialEligibilityOpen = true;
    for (final target in _entryTargets) {
      final tracked = _preparations[target];
      if (tracked != null && !_invalidatedInitialSessions.contains(target) &&
          _matches(tracked.identity.visit) &&
          tracked.coordinator.isPending(tracked.identity)) {
        _pendingInitialTargets[target] = tracked;
      }
    }
  }

  void _maybeCancelEntryIntent() {
    if (!_entryIntent || _entryTargets.isEmpty) return;
    final hasReady = _readyOutputs.values.any((output) => _entryTargets.contains((
      logicalDeviceId: output.identity.logicalDeviceId,
      connectionSessionId: output.identity.connectionSessionId,
    )));
    if (hasReady) return;
    final allFinished = _entryTargets.every((target) {
      if (_invalidatedInitialSessions.contains(target)) return true;
      final tracked = _preparations[target];
      return tracked != null && !tracked.coordinator.isPending(tracked.identity);
    });
    if (allFinished) {
      _entryIntent = false;
      _clearInitialEligibility();
    }
  }

  /// Called by the state publisher for the already-bound host cycle.
  bool updateIngressGate({required UnityDeviceVisit visit, required bool canAcceptStart,
      required int closedSyncGeneration, required int minimumRelayRevision}) =>
      _reduce(_GateUpdateEvent(visit, canAcceptStart, closedSyncGeneration, minimumRelayRevision));

  bool _updateGate(UnityDeviceVisit visit, bool canAcceptStart,
      int closedSyncGeneration, int minimumRelayRevision) {
    if (!_matches(visit) || _gate.hostVisitToken == null) return false;
    _gate.update(canAcceptStart: canAcceptStart, closedSyncGeneration: closedSyncGeneration,
      minimumRelayRevision: minimumRelayRevision);
    return true;
  }

  /// The publisher calls this only for a verified complete close relay.
  bool consumeEntryIntent({required UnityDeviceOperationIdentity operation,
      required int hostVisitToken, required int closedSyncGeneration,
      required int relayedRevision}) => _reduce(_EntryRelayEvent(
    operation, hostVisitToken, closedSyncGeneration, relayedRevision,
  ));

  bool _consumeEntryIntent(UnityDeviceOperationIdentity operation, int hostVisitToken,
      int closedSyncGeneration, int relayedRevision) {
    if (!isCurrentOperation(operation) || !_entryIntent || !_shown ||
        !_gate.permitsClosedRelay(hostVisitToken: hostVisitToken,
          closedSyncGeneration: closedSyncGeneration, relayedRevision: relayedRevision)) return false;
    final targets = _entryTargets.toSet();
    return _startPlayback(_readyOutputs.values.where((output) => targets.contains((
      logicalDeviceId: output.identity.logicalDeviceId,
      connectionSessionId: output.identity.connectionSessionId,
    ))).toList(growable: false));
  }

  /// An app-lifetime host owner may turn an explicit resync into recovery.
  void setResyncRequestHandler(bool Function(UnityDeviceVisit visit)? handler) {
    _resyncRequestHandler = handler;
  }

  bool requestResync(UnityDeviceVisit visit) {
    if (_disposed || !_matches(visit)) return false;
    final handler = _resyncRequestHandler;
    return handler == null ? recordResync(visit) : handler(visit);
  }

  /// Records a resync after the host owner has selected its recovery phase.
  bool recordResync(UnityDeviceVisit visit) {
    final event = _VisitEvent(_VisitAction.resync, visit);
    final nested = _reductionDepth > 0;
    final previous = _visit;
    final accepted = _reduce(event);
    // Recovery selects a new phase within an outer reduction. Publish its
    // fresh revision before the send pump is rebound to that phase.
    if (nested && accepted) _recordAvailability(event, previous, true);
    return accepted;
  }

  bool _requestResync(UnityDeviceVisit visit) {
    if (!_matches(visit)) return false;
    _resyncGeneration++;
    return true;
  }

  bool _matches(UnityDeviceVisit visit) =>
      _visit?.token == visit.token &&
      _visit?.sessionGeneration == visit.sessionGeneration;

  bool bindHostVisit({
    required UnityDeviceVisit visit,
    required int hostVisitToken,
  }) => _reduce(_HostBindingEvent(visit, hostVisitToken));

  bool _bindHostVisit({
    required UnityDeviceVisit visit,
    required int hostVisitToken,
  }) {
    if (!_matches(visit) || _gateEntryId == null) return false;
    return _gate.bindHost(
      entryOperationId: _gateEntryId!,
      hostVisitToken: hostVisitToken,
      nowMs: clock.elapsedMilliseconds,
    );
  }

  /// Called by the preparation coordinator after its session, capability,
  /// executor and grant checks. This alone does not make a device ready.
  bool recordConfirmedBinding({
    required UnityDeviceVisit visit,
    required UnityOutputBinding binding,
    required DeviceOutputControlState state,
  }) => _reduce(_InstallBindingEvent(visit, binding, state));

  bool _recordConfirmedBinding({
    required UnityDeviceVisit visit,
    required UnityOutputBinding binding,
    required DeviceOutputControlState state,
  }) {
    if (!_matches(visit)) return false;
    return _bindings.install(binding: binding, state: state);
  }

  void observeBindingState({
    required UnityDeviceVisit visit,
    required DeviceOutputGrant grant,
    required DeviceOutputControlState state,
  }) {
    _reduce(_ObserveBindingEvent(visit, grant, state));
  }

  bool _observeBindingState({
    required UnityDeviceVisit visit,
    required DeviceOutputGrant grant,
    required DeviceOutputControlState state,
  }) {
    if (!_matches(visit)) return false;
    _bindings.observe(grant: grant, state: state);
    return true;
  }

  /// Accepts only the exact grant already confirmed by the preparation owner.
  bool installConfirmedReady({
    required DevicePreparationIdentity identity,
    required DeviceOutputGrant grant,
    required DeviceOutputExecutor executor,
    required DeviceOutputControlState state,
    required DevicePreparationCoordinator preparations,
  }) => _reduce(_ReadyInstalledEvent(identity, grant, executor, state, preparations));

  bool _installReady(DevicePreparationIdentity identity, DeviceOutputGrant grant,
      DeviceOutputExecutor executor, DeviceOutputControlState state,
      DevicePreparationCoordinator preparations) {
    final tracker = _cleanupTracker;
    final latest = preparations.grantLedger.currentState(grant.target);
    if (tracker == null || !identical(tracker, preparations.cleanupTracker) ||
        !preparations.isConfirmedGrant(identity, grant) ||
        grant.owner != DeviceOutputOwner.story || !state.isActive(grant) ||
        (latest != null && latest.revision >= state.revision && !latest.isActive(grant)) ||
        state.revision < 0 || !executor.isUsable || !executor.hasSequencer ||
        !identical(executor.grant.id, grant.id) || executor.grant.target != grant.target ||
        !isPreparationCurrent(identity, executor.capability) || tracker.isIsolated(grant.target) ||
        preparations.grantLedger.isIsolated(grant.target)) {
      return false;
    }
    final previous = _readyOutputs[grant.target.key];
    if (previous != null) {
      if (state.revision < previous.revision ||
          (state.revision == previous.revision && !identical(previous.grant.id, grant.id)) ||
          (identical(previous.grant.id, grant.id) && !identical(previous.executor, executor))) return false;
      if (!identical(previous.grant.id, grant.id)) {
        _dropReady(previous);
        if (tracker.isIsolated(grant.target) || preparations.grantLedger.isIsolated(grant.target)) return false;
      }
    }
    final output = UnityReadyOutput(
      identity: identity, grant: grant, executor: executor, state: state,
    );
    final wasEmpty = _readyOutputs.isEmpty;
    _readyOutputs[grant.target.key] = output;
    if (wasEmpty) _gate.invalidate(close: false);
    final target = (logicalDeviceId: identity.logicalDeviceId,
        connectionSessionId: identity.connectionSessionId);
    final initial = _pendingInitialTargets[target];
    if (initial != null && identical(initial.identity, identity) &&
        identical(initial.coordinator, preparations)) {
      _pendingInitialTargets.remove(target);
      if (_playbackEnabled && _initialJoinGeneration == _playbackGeneration &&
          _activeOutputs.isNotEmpty && !_activeOutputs.containsKey(grant.target.key)) {
        final binding = UnityOutputBinding(playbackGeneration: _playbackGeneration, grant: grant);
        if (_bindings.install(binding: binding, state: state)) {
          _activeOutputs[grant.target.key] = binding;
        }
      }
    }
    return true;
  }

  bool invalidateReady(DevicePreparationIdentity identity, DeviceOutputGrant grant) =>
      _reduce(_ReadyLostEvent(identity, grant));

  bool _invalidateReady(DevicePreparationIdentity identity, DeviceOutputGrant grant) {
    final current = _readyOutputs[grant.target.key];
    if (current == null || !identical(current.identity, identity) ||
        !identical(current.grant.id, grant.id)) return false;
    _dropReady(current);
    return true;
  }

  void _dropReady(UnityReadyOutput output) {
    final key = output.grant.target.key;
    if (!identical(_readyOutputs[key], output)) return;
    _readyOutputs.remove(key);
    final wasActive = _activeOutputs.remove(key) != null;
    _invalidatedInitialSessions.add((logicalDeviceId: output.identity.logicalDeviceId,
      connectionSessionId: output.identity.connectionSessionId));
    _bindings.remove(output.grant);
    _compatibilityOutputs.remove(key);
    final overallFailure = wasActive && _activeOutputs.isEmpty;
    if (_readyOutputs.isEmpty || overallFailure) {
      _gate.invalidate(close: _readyOutputs.isEmpty);
    }
    if (overallFailure) {
      _playbackEnabled = false;
      _clearInitialEligibility();
      _compatibilityOutputs.clear();
      _entryIntent = false;
    }
    _maybeCancelEntryIntent();
    output.executor.invalidate();
    _cleanupTracker?.grantLedger.endRoute(output.grant);
  }

  /// Synchronous shadow ingress. No output resources exist at this stage.
  void receive(UnityIngressMessage ingress) {
    _reduce(_IngressEvent(ingress));
  }

  bool _receive(UnityIngressMessage ingress) {
    final latest = _readDeviceObservations?.call();
    if (latest != null) _observeDeviceChanges(latest);
    final message = ingress.message;
    final currentVisit = _visit;
    final accountCurrent = currentVisit != null &&
        (_isActiveSession == null || _isActiveSession(currentVisit.sessionGeneration));
    UnitySignal? signal;
    if (message.type == UnityToFlutterMessages.bluetoothSignal) {
      signal = UnitySignal.parse(message.data, ingress.dartReceivedAtMs);
      if (signal == null) {
        _invalidSignals++;
        return false;
      }
    }
    final native = ingress.nativeEvidence;
    final evidence =
        native == null
            ? null
            : UnityIngressEvidence(
              hostVisitToken: native.hostVisitToken,
              gateGeneration: native.gateGeneration,
              allowedAtIngress: native.allowedAtIngress,
              closedSyncGeneration: native.closedSyncGeneration,
              relayedRevision: native.relayedRevision,
            );
    final isStop =
        (signal != null && signal.isIdle) ||
        message.type == UnityToFlutterMessages.bluetoothSignalEnded ||
        (message.type == UnityToFlutterMessages.bluetoothToggle &&
            message.data['enabled'] == false);
    if (isStop) {
      if (accountCurrent && _gate.permitsStop(evidence)) {
        _lastIngressSnapshot = null;
        _lastStopAtMs = ingress.dartReceivedAtMs;
        if (message.type == UnityToFlutterMessages.bluetoothToggle) {
          _ordinaryStop(ingress.dartReceivedAtMs);
        } else {
          for (final output in _activeReadyOutputs()) {
            output.executor.requestStop(ingress.dartReceivedAtMs);
          }
        }
      }
      return true;
    }
    final isStart =
        (signal != null && !signal.isIdle) ||
        (message.type == UnityToFlutterMessages.bluetoothToggle &&
            message.data['enabled'] == true);
    if (!isStart) return false;
    if (!accountCurrent || !_gate.permits(evidence) || !connected) {
      _rejectedStarts++;
      return false;
    }
    if (message.type == UnityToFlutterMessages.bluetoothToggle) {
      if (_playbackEnabled) return true;
      _compatibilityOutputs.clear();
      return _startPlayback(_readyOutputs.values.toList(growable: false));
    }
    if (!_playbackEnabled &&
        !_startPlayback(_compatibilityOutputs.values.toList(growable: false))) {
      _rejectedStarts++;
      return false;
    }
    final snapshot = UnityOutputBindingSnapshot(
      dartReceivedAtMs: ingress.dartReceivedAtMs,
      bindings: _activeOutputs.values,
    );
    _lastIngressSnapshot = snapshot;
    final executors = <DeviceOutputGrantId, DeviceOutputExecutor>{};
    for (final output in _activeReadyOutputs()) {
      executors[output.grant.id] = output.executor;
    }
    final dispatch = DeviceOutputDispatch.capture(signal: signal!, snapshot: snapshot,
      executors: executors, isCurrent: isOutputBindingCurrent);
    for (final branch in dispatch.branches) { branch.executor.enqueue(branch); }
    return true;
  }

  List<UnityReadyOutput> _activeReadyOutputs() {
    final outputs = <UnityReadyOutput>[];
    for (final binding in _activeOutputs.values) {
      final ready = _readyOutputs[binding.grant.target.key];
      if (ready != null && identical(ready.grant.id, binding.grant.id) && ready.executor.isUsable) {
        outputs.add(ready);
      }
    }
    return outputs;
  }

  bool _startPlayback(List<UnityReadyOutput> candidates) {
    if (_visit == null || candidates.isEmpty) return false;
    final selected = <UnityReadyOutput>[];
    for (final candidate in candidates) {
      final current = _readyOutputs[candidate.grant.target.key];
      if (current != null && identical(current.grant.id, candidate.grant.id) &&
          current.executor.hasSequencer && _readyCurrentForIngress(current)) {
        selected.add(current);
      }
    }
    if (selected.isEmpty) return false;
    final generation = ++_playbackGeneration;
    final bindInitial = _entryIntent && _initialEligibilityOpen;
    _activeOutputs.clear();
    _bindings.clear();
    for (final output in selected) {
      final binding = UnityOutputBinding(playbackGeneration: generation, grant: output.grant);
      if (_bindings.install(binding: binding, state: output.state)) {
        _activeOutputs[output.grant.target.key] = binding;
      }
    }
    _playbackEnabled = _activeOutputs.isNotEmpty;
    if (_playbackEnabled) {
      _initialJoinGeneration = bindInitial ? generation : null;
      _compatibilityOutputs.clear();
      _entryIntent = false;
    }
    return _playbackEnabled;
  }

  void _ordinaryStop(int receivedAtMs) {
    final active = _activeReadyOutputs();
    if (active.isNotEmpty) {
      _compatibilityOutputs
        ..clear()
        ..addEntries(active.map((output) => MapEntry(output.grant.target.key, output)));
    }
    _entryIntent = false;
    _clearInitialEligibility();
    _playbackEnabled = false;
    _activeOutputs.clear();
    _bindings.clear();
    for (final output in active) { output.executor.requestStop(receivedAtMs); }
  }

  void _clearInitialEligibility() {
    _initialEligibilityOpen = false;
    _initialJoinGeneration = null;
    _pendingInitialTargets.clear();
  }

  /// Communication failures close locally before any asynchronous publish.
  bool forceClose(UnityDeviceOperationIdentity operation, {required int receivedAtMs}) =>
      _reduce(_ForceCloseEvent(operation, receivedAtMs));

  bool restartHandshake(UnityDeviceOperationIdentity operation, {required bool newEntryId, int? deadlineMs}) =>
      _reduce(_RestartHandshakeEvent(operation, newEntryId, deadlineMs));

  bool _restartHandshake(UnityDeviceOperationIdentity operation, bool newEntryId, int? deadlineMs) {
    if (!isCurrentOperation(operation) || _gateEntryId == null) return false;
    if (deadlineMs != null && clock.elapsedMilliseconds >= deadlineMs) return false;
    if (newEntryId) _gateEntryId = _newHostEntryId(operation.visit);
    _startupDeadlineMs = deadlineMs ?? clock.elapsedMilliseconds + timeouts.startup.inMilliseconds;
    _gate.begin(entryOperationId: _gateEntryId!, deadlineMs: _startupDeadlineMs!);
    return true;
  }

  bool _forceClose(UnityDeviceOperationIdentity operation, int receivedAtMs) {
    if (!isCurrentOperation(operation)) return false;
    final active = _activeReadyOutputs();
    _gate.invalidate(close: true);
    _entryIntent = false;
    _clearInitialEligibility();
    _playbackEnabled = false;
    _activeOutputs.clear();
    _compatibilityOutputs.clear();
    _bindings.clear();
    _lastIngressSnapshot = null;
    for (final output in active) {
      output.executor.requestStop(receivedAtMs);
    }
    return true;
  }

  bool endVisit(UnityDeviceVisit visit) =>
      _reduce(_VisitEvent(_VisitAction.end, visit));

  bool _endVisit(UnityDeviceVisit visit) {
    if (_visit?.token != visit.token ||
        _visit?.sessionGeneration != visit.sessionGeneration) {
      return false;
    }
    _gate.end(_gateEntryId!);
    _visit = null;
    _entryIntent = false;
    _clearInitialEligibility();
    _preparations.clear();
    _invalidatedInitialSessions.clear();
    _playbackEnabled = false;
    _activeOutputs.clear();
    _compatibilityOutputs.clear();
    for (final output in _readyOutputs.values.toList(growable: false)) {
      _dropReady(output);
    }
    _bindings.clear();
    _entryTargets = const [];
    _lastIngressSnapshot = null;
    _lastStopAtMs = null;
    _gateEntryId = null;
    _shown = false;
    _startupDeadlineMs = null;
    return true;
  }

  /// Session termination invalidates exactly the previous active generation.
  void onSessionSnapshot(SessionSnapshot snapshot) {
    _reduce(_SessionEvent(snapshot));
  }

  bool _onSessionSnapshot(SessionSnapshot snapshot) {
    final current = _visit;
    if (snapshot.status == SessionStatus.terminating) {
      final invalidated = snapshot.generation - 1;
      if (invalidated > _invalidatedSessionGeneration) {
        _invalidatedSessionGeneration = invalidated;
      }
    }
    if (current != null && snapshot.generation > current.sessionGeneration) {
      _endVisit(current);
    }
    return true;
  }

  void observeDeviceChanges(List<UnityDeviceObservation> observations) {
    _reduce(_DeviceObservationsEvent(List.unmodifiable(observations)));
  }

  void attachCleanupTracker(DeviceCleanupTracker tracker) {
    _reduce(_AttachCleanupEvent(tracker));
  }

  bool _attachCleanupTracker(DeviceCleanupTracker tracker) {
    if (_cleanupTracker != null && !identical(_cleanupTracker, tracker)) {
      throw StateError('A cleanup tracker is already attached');
    }
    _cleanupTracker = tracker;
    return true;
  }

  void observeCleanupChanged() => _reduce(const _CleanupChangedEvent());

  bool _onCleanupChanged() {
    _cleanupRevision++;
    final tracker = _cleanupTracker;
    if (tracker != null) {
      for (final entry in _preparations.entries) {
        final target = DeviceSignalControlTarget(
          logicalDeviceId: entry.key.logicalDeviceId,
          connectionSessionId: entry.key.connectionSessionId,
        );
        if (tracker.isIsolated(target) || tracker.grantLedger.isIsolated(target)) {
          _invalidatedInitialSessions.add(entry.key);
          _pendingInitialTargets.remove(entry.key);
        }
      }
      for (final output in _readyOutputs.values.toList(growable: false)) {
        final latest = tracker.grantLedger.currentState(output.grant.target);
        if (tracker.isIsolated(output.grant.target) || tracker.grantLedger.isIsolated(output.grant.target) ||
            (latest != null && latest.revision >= output.revision && !latest.isActive(output.grant))) {
          _dropReady(output);
        }
      }
    }
    _maybeCancelEntryIntent();
    return true;
  }

  void observeCatalogSessions(Map<String, int> sessions) =>
      _reduce(_CatalogSessionsEvent(Map.unmodifiable(sessions)));

  bool _observeCatalogSessions(Map<String, int> sessions) {
    final previous = Map<String, int>.of(_catalogSessions);
    _catalogSessions
      ..clear()
      ..addAll(sessions);
    for (final entry in previous.entries) {
      if (sessions[entry.key] != entry.value) {
        final target = DeviceSignalControlTarget(
          logicalDeviceId: entry.key,
          connectionSessionId: entry.value,
        );
        _cleanupTracker?.grantLedger.sessionEnded(target);
        _cleanupTracker?.sessionEnded(target);
      }
    }
    return true;
  }

  void _captureEntryTargets() {
    final latest = _readDeviceObservations?.call();
    if (latest != null) _observeDeviceChanges(latest);
    _entryTargets = connectedTargets;
  }

  bool _observeDeviceChanges(List<UnityDeviceObservation> observations) {
    final sessions = _readCatalogSessions?.call();
    if (sessions != null) _observeCatalogSessions(sessions);
    final next = {for (final value in observations) value.logicalDeviceId: value};
    for (final entry in _preparations.entries) {
      final previous = _deviceObservations[entry.key.logicalDeviceId];
      final current = next[entry.key.logicalDeviceId];
      final oldCapability = previous?.capability;
      final newCapability = current?.capability;
      final changedCapability = oldCapability != null &&
          (newCapability == null || oldCapability.capabilityVersion != newCapability.capabilityVersion ||
           oldCapability.supportedChannels.length != newCapability.supportedChannels.length ||
           !oldCapability.supportedChannels.containsAll(newCapability.supportedChannels));
      if (current?.connectionSessionId != entry.key.connectionSessionId || changedCapability ||
          (newCapability != null &&
              (newCapability.logicalDeviceId != entry.key.logicalDeviceId ||
               newCapability.connectionSessionId != entry.key.connectionSessionId))) {
        _invalidatedInitialSessions.add(entry.key);
        _pendingInitialTargets.remove(entry.key);
      }
    }
    _bindings.retainWhere((binding) {
      final target = binding.grant.target;
      final previous = _deviceObservations[target.logicalDeviceId];
      final current = next[target.logicalDeviceId];
      if (previous == null || current == null ||
          previous.connectionSessionId != target.connectionSessionId ||
          current.connectionSessionId != target.connectionSessionId) return false;
      final oldCapability = previous.capability;
      final newCapability = current.capability;
      return oldCapability != null && newCapability != null &&
          oldCapability.capabilityVersion == newCapability.capabilityVersion &&
          oldCapability.supportedChannels.length == newCapability.supportedChannels.length &&
          oldCapability.supportedChannels.containsAll(newCapability.supportedChannels);
    });
    _deviceObservations
      ..clear()
      ..addAll(next);
    for (final output in _readyOutputs.values.toList(growable: false)) {
      final observed = next[output.identity.logicalDeviceId];
      final current = observed?.capability;
      final expected = output.executor.capability;
      if (observed?.connectionSessionId != output.identity.connectionSessionId ||
          current == null || current.logicalDeviceId != expected.logicalDeviceId ||
          current.connectionSessionId != expected.connectionSessionId ||
          current.capabilityVersion != expected.capabilityVersion ||
          current.supportedChannels.length != expected.supportedChannels.length ||
          !current.supportedChannels.containsAll(expected.supportedChannels) ||
          !output.executor.isUsable) {
        _dropReady(output);
      }
    }
    _maybeCancelEntryIntent();
    return true;
  }
}

final unityDeviceBridgeProvider = Provider<UnityDeviceBridge>((ref) {
  final lifecycle = ref.read(sessionLifecycleProvider);
  Map<String, int>? readCatalogSessions() {
    try {
      return {
        for (final device in ref.read(deviceConnectionRuntimeCatalogProvider).devices)
          device.logicalDeviceId: device.connectionSessionId,
      };
    } on StateError catch (error) {
      if (error.message == 'Tried to read a provider from a ProviderContainer that was already disposed') {
        return null;
      }
      rethrow;
    }
  }
  final bridge = UnityDeviceBridge(
    clock: StopwatchUnityDeviceClock(),
    isActiveSession: lifecycle.isActiveGeneration,
    readDeviceObservations: () => ref.read(unityDeviceObservationsProvider),
    readCatalogSessions: readCatalogSessions,
  );
  bridge.observeDeviceChanges(ref.read(unityDeviceObservationsProvider));
  ref.listen(unityDeviceObservationsProvider, (_, next) {
    final catalog = ref.read(deviceConnectionRuntimeCatalogProvider);
    bridge.observeCatalogSessions({
      for (final device in catalog.devices) device.logicalDeviceId: device.connectionSessionId,
    });
    bridge.observeDeviceChanges(next);
  });
  final sessionSubscription = lifecycle.changes.listen(
    bridge.onSessionSnapshot,
  );
  ref.onDispose(() => unawaited(sessionSubscription.cancel()));
  ref.onDispose(bridge.dispose);
  return bridge;
});

/// Story only receives the interface, while the implementation stays app-wide.
final storyUnityDeviceBridgeProvider = Provider<StoryUnityDeviceBridge>(
  (ref) => ref.read(unityDeviceBridgeProvider),
);

/// Shared across visits so late cleanup cannot be lost with a Story route.
final unityDeviceCleanupTrackerProvider = Provider<DeviceCleanupTracker>((ref) {
  final bridge = ref.watch(unityDeviceBridgeProvider);
  final tracker = DeviceCleanupTracker(
    actions: ref.read(deviceControlActionsProvider),
    nowMs: () => bridge.clock.elapsedMilliseconds,
    onChanged: bridge.observeCleanupChanged,
    dispatch: bridge.dispatchAsyncEvent,
    timeout: bridge.timeouts.cleanup,
    recoveryTimeout: bridge.timeouts.authorizationObservationRecovery,
  );
  bridge.attachCleanupTracker(tracker);
  Map<String, int> sessions(DeviceConnectionRuntimeCatalog catalog) => {
    for (final device in catalog.devices) device.logicalDeviceId: device.connectionSessionId,
  };
  bridge.observeCatalogSessions(sessions(ref.read(deviceConnectionRuntimeCatalogProvider)));
  ref.listen(deviceConnectionRuntimeCatalogProvider, (_, next) {
    bridge.observeCatalogSessions(sessions(next));
  });
  ref.onDispose(tracker.dispose);
  return tracker;
});

/// Independent app-lifetime ledger. Production preparation is wired in C6b/A9.
final unityDeviceGrantLedgerProvider = Provider<DeviceGrantLedger>((ref) {
  final bridge = ref.watch(unityDeviceBridgeProvider);
  final ledger = ref.watch(unityDeviceCleanupTrackerProvider).grantLedger;
  Map<String, int> sessions(DeviceConnectionRuntimeCatalog catalog) => {
    for (final device in catalog.devices) device.logicalDeviceId: device.connectionSessionId,
  };
  var previous = sessions(ref.read(deviceConnectionRuntimeCatalogProvider));
  ref.listen(deviceConnectionRuntimeCatalogProvider, (_, next) {
    final current = sessions(next);
    for (final entry in previous.entries) {
      if (current[entry.key] != entry.value) {
        final target = DeviceSignalControlTarget(
          logicalDeviceId: entry.key, connectionSessionId: entry.value);
        bridge.dispatchAsyncEvent(() => ledger.sessionEnded(target));
      }
    }
    previous = current;
  });
  return ledger;
});
