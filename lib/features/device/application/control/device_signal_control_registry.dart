import 'dart:async';

import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import 'device_control_domain.dart';
import 'device_output_mode.dart';
import 'signal_arbitration_policy.dart';
import 'signal_control_coordinator.dart';

/// One currently connected BLE device session that may receive control.
class DeviceSignalControlTarget {
  const DeviceSignalControlTarget({
    required this.logicalDeviceId,
    required this.connectionSessionId,
  });

  /// Registry-confirmed logical identity. Platform identifiers may rotate and
  /// must never be used to select a business control domain.
  final String logicalDeviceId;

  /// Monotonically increasing [BleConnectionManager] connection generation.
  final int connectionSessionId;

  String get key => '$logicalDeviceId#$connectionSessionId';

  bool get isValid =>
      logicalDeviceId.trim().isNotEmpty && connectionSessionId > 0;

  @override
  bool operator ==(Object other) =>
      other is DeviceSignalControlTarget &&
      logicalDeviceId == other.logicalDeviceId &&
      connectionSessionId == other.connectionSessionId;

  @override
  int get hashCode => Object.hash(logicalDeviceId, connectionSessionId);
}

enum DeviceControlStatus { idle, transitioning, granted, revoked, unavailable }

enum ControlRevocationReason {
  replaced,
  released,
  stopped,
  disconnected,
  degraded,
  sessionReplaced,
  sessionTerminated,
  safetyStopFailed,
}

/// Business-visible control state for exactly one connected device session.
///
/// It deliberately has no UUID, platform device ID, profile or lease. UI and
/// feature services consume this state; BLE Core only reports transport facts.
class DeviceControlState {
  const DeviceControlState({
    required this.requestedMode,
    required this.effectiveMode,
    required this.status,
    this.revocationReason,
  });

  const DeviceControlState.initial()
    : requestedMode = SignalMode.off,
      effectiveMode = SignalMode.off,
      status = DeviceControlStatus.idle,
      revocationReason = null;

  final SignalMode requestedMode;
  final SignalMode effectiveMode;
  final DeviceControlStatus status;
  final ControlRevocationReason? revocationReason;

  DeviceControlState copyWith({
    SignalMode? requestedMode,
    SignalMode? effectiveMode,
    DeviceControlStatus? status,
    ControlRevocationReason? revocationReason,
    bool clearRevocationReason = false,
  }) => DeviceControlState(
    requestedMode: requestedMode ?? this.requestedMode,
    effectiveMode: effectiveMode ?? this.effectiveMode,
    status: status ?? this.status,
    revocationReason: clearRevocationReason
        ? null
        : revocationReason ?? this.revocationReason,
  );
}

/// Application-layer router and state owner for device-scoped signal control.
///
/// The current product can register only one target. Keeping the real BLE
/// connection target in the API prevents global UI state from becoming an
/// accidental BLE ownership mechanism when simultaneous device control is
/// introduced.
class DeviceSignalControlRegistry {
  final Map<String, _DeviceControlSlot> _slots = {};
  final Map<String, DeviceControlDomain> _domains = {};
  final Map<BleSignalArbitrator, String> _arbitratorOwners = {};
  final Map<SignalControlCoordinator, String> _coordinatorOwners = {};
  final _domainRegisteredController =
      StreamController<DeviceControlDomain>.broadcast();

  /// Published after an exact target's production domain has replaced any
  /// compatibility slot. UI adapters use it to attach target-local producers
  /// without polling or inferring readiness from a connection projection.
  Stream<DeviceControlDomain> get domainRegistered =>
      _domainRegisteredController.stream;

  void register({
    required DeviceSignalControlTarget target,
    required SignalControlCoordinator coordinator,
    required BleSignalArbitrator arbitrator,
    required bool Function() isSessionOutputEnabled,
    required bool Function() isDeviceReady,
  }) {
    if (!target.isValid) {
      throw ArgumentError.value(
        target,
        'target',
        'A control target requires a non-empty logicalDeviceId and a positive '
            'connectionSessionId.',
      );
    }
    final existing = _slots[target.key];
    if (existing != null) {
      _releaseOwnership(existing);
      existing.dispose();
    }
    _assertIndependentDomain(
      target: target,
      coordinator: coordinator,
      arbitrator: arbitrator,
    );
    final slot = _DeviceControlSlot(
      target: target,
      coordinator: coordinator,
      arbitrator: arbitrator,
      isSessionOutputEnabled: isSessionOutputEnabled,
      isDeviceReady: isDeviceReady,
    );
    _slots[target.key] = slot;
    _arbitratorOwners[arbitrator] = target.key;
    _coordinatorOwners[coordinator] = target.key;
    coordinator.bindOutputTarget(
      BleDeviceOutputTarget(
        logicalDeviceId: target.logicalDeviceId,
        connectionSessionId: target.connectionSessionId,
      ),
    );
    slot.start();
  }

  /// Registers an owned, per-target runtime domain.
  ///
  /// This is the production entry point: it makes the Registry responsible for
  /// disposing the exact arbitrator and producers when that Session ends.
  /// The lower-level [register] remains available for focused unit fixtures.
  void registerDomain({
    required DeviceControlDomain domain,
    required bool Function() isSessionOutputEnabled,
    required bool Function() isDeviceReady,
  }) {
    final previous = _domains.remove(domain.target.key);
    if (previous != null && !identical(previous, domain)) {
      previous.dispose();
    }
    _domains[domain.target.key] = domain;
    register(
      target: domain.target,
      coordinator: domain.coordinator,
      arbitrator: domain.arbitrator,
      isSessionOutputEnabled: isSessionOutputEnabled,
      isDeviceReady: isDeviceReady,
    );
    if (!_domainRegisteredController.isClosed) {
      _domainRegisteredController.add(domain);
    }
  }

  DeviceControlDomain? domainOf(DeviceSignalControlTarget target) =>
      _domains[target.key];

  Future<SignalControlResult> handle(
    DeviceSignalControlTarget target,
    SignalControlIntent intent,
  ) {
    final slot = _slotFor(target);
    return slot.handle(intent);
  }

  DeviceControlState? stateOf(DeviceSignalControlTarget target) =>
      _slots[target.key]?.state;

  Stream<DeviceControlState> watch(DeviceSignalControlTarget target) =>
      _slotFor(target).states;

  /// Invalidates only the exact logical-device session.
  ///
  /// Session counters belong to individual Managers, so equal numeric values
  /// across two devices are expected and must never form an invalidation key.
  Future<void> invalidateTarget(
    DeviceSignalControlTarget target, {
    ControlRevocationReason reason = ControlRevocationReason.sessionTerminated,
  }) async {
    await _slots[target.key]?.invalidate(reason);
  }

  /// Ends exactly one physical control session before its Registry entry is
  /// removed. Other logical-device control domains remain untouched.
  Future<void> disconnectTarget(DeviceSignalControlTarget target) async {
    await invalidateTarget(
      target,
      reason: ControlRevocationReason.disconnected,
    );
    await removeTarget(target);
  }

  Future<void> removeTarget(DeviceSignalControlTarget target) async {
    final slot = _slots.remove(target.key);
    if (slot != null) {
      _releaseOwnership(slot);
      _unbindCoordinatorTarget(slot);
    }
    slot?.dispose();
    _domains.remove(target.key)?.dispose();
  }

  void dispose() {
    for (final slot in _slots.values) {
      _unbindCoordinatorTarget(slot);
      slot.dispose();
    }
    _slots.clear();
    for (final domain in _domains.values) {
      domain.dispose();
    }
    _domains.clear();
    _arbitratorOwners.clear();
    _coordinatorOwners.clear();
    _domainRegisteredController.close();
  }

  void _assertIndependentDomain({
    required DeviceSignalControlTarget target,
    required SignalControlCoordinator coordinator,
    required BleSignalArbitrator arbitrator,
  }) {
    final existingArbitratorTarget = _arbitratorOwners[arbitrator];
    if (existingArbitratorTarget != null &&
        existingArbitratorTarget != target.key) {
      throw StateError(
        'BleSignalArbitrator is already bound to '
        '$existingArbitratorTarget; each control target requires an '
        'independent arbitration domain.',
      );
    }
    final existingCoordinatorTarget = _coordinatorOwners[coordinator];
    if (existingCoordinatorTarget != null &&
        existingCoordinatorTarget != target.key) {
      throw StateError(
        'SignalControlCoordinator is already bound to '
        '$existingCoordinatorTarget; each control target requires an '
        'independent control domain.',
      );
    }
  }

  void _releaseOwnership(_DeviceControlSlot slot) {
    if (_arbitratorOwners[slot.arbitrator] == slot.target.key) {
      _arbitratorOwners.remove(slot.arbitrator);
    }
    if (_coordinatorOwners[slot.coordinator] == slot.target.key) {
      _coordinatorOwners.remove(slot.coordinator);
    }
  }

  void _unbindCoordinatorTarget(_DeviceControlSlot slot) {
    slot.coordinator.unbindOutputTarget(
      BleDeviceOutputTarget(
        logicalDeviceId: slot.target.logicalDeviceId,
        connectionSessionId: slot.target.connectionSessionId,
      ),
    );
  }

  _DeviceControlSlot _slotFor(DeviceSignalControlTarget target) {
    final slot = _slots[target.key];
    if (slot == null) {
      throw StateError('No active signal-control context for ${target.key}');
    }
    return slot;
  }
}

class _DeviceControlSlot {
  _DeviceControlSlot({
    required this.target,
    required this.coordinator,
    required this.arbitrator,
    required this.isSessionOutputEnabled,
    required this.isDeviceReady,
  });

  final DeviceSignalControlTarget target;
  final SignalControlCoordinator coordinator;
  final BleSignalArbitrator arbitrator;
  final bool Function() isSessionOutputEnabled;
  final bool Function() isDeviceReady;
  final StreamController<DeviceControlState> _states =
      StreamController<DeviceControlState>.broadcast();
  StreamSubscription<BleOutputArbitrationEvent>? _arbitrationSubscription;
  final Set<int> _expectedRevocations = {};
  DeviceControlState state = const DeviceControlState.initial();
  BleOutputLease? _lease;

  Stream<DeviceControlState> get states => _states.stream;

  void start() {
    _arbitrationSubscription = arbitrator.events.listen(_onArbitrationEvent);
  }

  Future<SignalControlResult> handle(SignalControlIntent intent) async {
    final previousState = state;
    final lease = _lease;
    if (lease != null) _expectedRevocations.add(lease.id);
    final requestedMode = switch (intent) {
      SelectSignalMode(:final mode) => mode,
      EnterStorySignalControl() => state.requestedMode,
      ExitStorySignalControl() => state.requestedMode,
    };
    _setState(
      state.copyWith(
        requestedMode: requestedMode,
        effectiveMode: SignalMode.off,
        status: DeviceControlStatus.transitioning,
        clearRevocationReason: true,
      ),
    );
    final result = await coordinator.handle(
      state: SignalControlState(
        mode: previousState.effectiveMode,
        requestedMode: previousState.requestedMode,
        sessionOutputEnabled: isSessionOutputEnabled(),
        deviceReady: isDeviceReady(),
      ),
      intent: intent,
    );
    switch (result) {
      case SignalControlApplied(:final mode, :final lease):
        _lease = lease;
        _setState(
          state.copyWith(
            effectiveMode: mode,
            status: mode == SignalMode.off
                ? DeviceControlStatus.idle
                : DeviceControlStatus.granted,
            clearRevocationReason: true,
          ),
        );
      case SignalControlRejected(:final failure):
        _lease = null;
        _setState(
          state.copyWith(
            effectiveMode: SignalMode.off,
            status:
                failure == SignalControlFailure.connectionUnavailable ||
                    failure == SignalControlFailure.safetyStopFailed
                ? DeviceControlStatus.unavailable
                : DeviceControlStatus.revoked,
            revocationReason: failure == SignalControlFailure.safetyStopFailed
                ? ControlRevocationReason.safetyStopFailed
                : null,
          ),
        );
    }
    return result;
  }

  void _onArbitrationEvent(BleOutputArbitrationEvent event) {
    final lease = event.lease;
    if (lease == null || !identical(lease, _lease)) return;
    if (event.type == BleOutputArbitrationEventType.leaseRevoked) {
      if (_expectedRevocations.remove(lease.id)) return;
      revoke(_mapRevocationReason(event.revocationReason));
    } else if (event.type == BleOutputArbitrationEventType.leaseReleased) {
      if (_expectedRevocations.remove(lease.id)) return;
      revoke(ControlRevocationReason.released);
    }
  }

  void revoke(ControlRevocationReason reason) {
    _lease = null;
    coordinator.revokeOutput();
    _setState(
      state.copyWith(
        effectiveMode: SignalMode.off,
        status:
            reason == ControlRevocationReason.disconnected ||
                reason == ControlRevocationReason.degraded ||
                reason == ControlRevocationReason.sessionReplaced ||
                reason == ControlRevocationReason.sessionTerminated ||
                reason == ControlRevocationReason.safetyStopFailed
            ? DeviceControlStatus.unavailable
            : DeviceControlStatus.revoked,
        revocationReason: reason,
      ),
    );
  }

  /// Closes this target's output authority and pending sender work before
  /// clearing the feature producers. The arbitrator is unique per Registry
  /// target, so this cannot invalidate another device's lease or queue.
  Future<void> invalidate(ControlRevocationReason reason) async {
    await arbitrator.invalidateSession(_sessionInvalidationFor(reason));
    revoke(reason);
  }

  void _setState(DeviceControlState next) {
    state = next;
    if (!_states.isClosed) _states.add(next);
  }

  ControlRevocationReason _mapRevocationReason(
    BleOutputLeaseRevocationReason? reason,
  ) => switch (reason) {
    BleOutputLeaseRevocationReason.replaced => ControlRevocationReason.replaced,
    BleOutputLeaseRevocationReason.released => ControlRevocationReason.released,
    BleOutputLeaseRevocationReason.stopped => ControlRevocationReason.stopped,
    BleOutputLeaseRevocationReason.disconnected =>
      ControlRevocationReason.disconnected,
    BleOutputLeaseRevocationReason.degraded => ControlRevocationReason.degraded,
    BleOutputLeaseRevocationReason.sessionReplaced =>
      ControlRevocationReason.sessionReplaced,
    BleOutputLeaseRevocationReason.sessionTerminated =>
      ControlRevocationReason.sessionTerminated,
    null => ControlRevocationReason.released,
  };

  BleSessionInvalidation _sessionInvalidationFor(
    ControlRevocationReason reason,
  ) => switch (reason) {
    ControlRevocationReason.disconnected => BleSessionInvalidation.disconnected,
    ControlRevocationReason.degraded => BleSessionInvalidation.degraded,
    ControlRevocationReason.sessionReplaced => BleSessionInvalidation.replaced,
    ControlRevocationReason.sessionTerminated =>
      BleSessionInvalidation.terminated,
    _ => BleSessionInvalidation.terminated,
  };

  void dispose() {
    unawaited(_arbitrationSubscription?.cancel());
    _states.close();
  }
}
