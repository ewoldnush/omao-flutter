import 'dart:async';

import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../domain/models/player_state.dart';
import 'signal_arbitration_policy.dart';
import 'signal_control_coordinator.dart';

/// One currently connected BLE device session that may receive control.
class DeviceSignalControlTarget {
  const DeviceSignalControlTarget({
    required this.platformDeviceId,
    required this.connectionSessionId,
  });

  /// Platform identifier is suitable for this connection lifecycle only.
  final String platformDeviceId;

  /// Monotonically increasing [BleConnectionManager] connection generation.
  final int connectionSessionId;

  String get key => '$platformDeviceId#$connectionSessionId';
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
    revocationReason:
        clearRevocationReason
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

  void register({
    required DeviceSignalControlTarget target,
    required SignalControlCoordinator coordinator,
    required BleSignalArbitrator arbitrator,
    required bool Function() isSessionOutputEnabled,
    required bool Function() isDeviceReady,
  }) {
    final existing = _slots[target.key];
    if (existing != null) {
      existing.dispose();
    }
    final slot = _DeviceControlSlot(
      target: target,
      coordinator: coordinator,
      arbitrator: arbitrator,
      isSessionOutputEnabled: isSessionOutputEnabled,
      isDeviceReady: isDeviceReady,
    );
    _slots[target.key] = slot;
    slot.start();
  }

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

  Future<void> invalidateSession(int connectionSessionId) async {
    final slots = _slots.values.where(
      (slot) => slot.target.connectionSessionId == connectionSessionId,
    );
    for (final slot in slots) {
      slot.revoke(ControlRevocationReason.sessionTerminated);
    }
  }

  Future<void> removeTarget(DeviceSignalControlTarget target) async {
    final slot = _slots.remove(target.key);
    slot?.dispose();
  }

  void dispose() {
    for (final slot in _slots.values) {
      slot.dispose();
    }
    _slots.clear();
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
            status:
                mode == SignalMode.off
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
            revocationReason:
                failure == SignalControlFailure.safetyStopFailed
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

  void dispose() {
    unawaited(_arbitrationSubscription?.cancel());
    _states.close();
  }
}
