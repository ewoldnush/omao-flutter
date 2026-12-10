import '../../features/device/application/control/device_control_actions.dart';
import 'compat/device_session_capability_adapter.dart';
import 'device_output_executor.dart';
import 'device_output_sequencer.dart';
import 'device_preparation_coordinator.dart';
import 'device_ready_coordinator.dart';
import 'unity_device_bridge.dart';

/// Builds the executor's single sequencer before installing a confirmed ready.
/// The idle classifier must be supplied by an integration with proven Device
/// ownership facts; no target-only or pending-stop heuristic is assumed here.
final class UnityReadyInstaller {
  UnityReadyInstaller({required this.bridge, required this.preparations,
      required bool Function(DeviceOutputGrant grant, DeviceOutputControlState state) isOwnIdleStopping,
      this.onReadyInstalled}) {
    _ready = DeviceReadyCoordinator(actions: preparations.actions, preparations: preparations,
      isCurrent: bridge.isPreparationCurrent, isOwnIdleStopping: isOwnIdleStopping,
      onReady: _install, onInvalidated: _invalidate);
  }

  final UnityDeviceBridge bridge;
  final DevicePreparationCoordinator preparations;
  final void Function()? onReadyInstalled;
  final Map<DeviceOutputGrantId, DeviceOutputSequencer> _sequencers = {};
  late final DeviceReadyCoordinator _ready;

  bool watch({required DevicePreparationIdentity identity, required DeviceOutputGrant grant,
      required UnityDeviceCapabilitySnapshot capability}) =>
    _ready.watch(identity: identity, grant: grant, capability: capability);

  void invalidate(DeviceOutputGrant grant) => _ready.invalidate(grant);
  void revalidate() => _ready.revalidate();
  void dispose() => _ready.dispose();

  void _install(DevicePreparationIdentity identity, DeviceOutputGrant grant,
      DeviceOutputExecutor executor, DeviceOutputControlState state) {
    if (!_sequencers.containsKey(grant.id)) {
      final sequencer = DeviceOutputSequencer(executor: executor,
        cleanupTracker: preparations.cleanupTracker,
        nowMs: preparations.nowMs, isCurrent: bridge.isBindingCurrent,
        stopTimeout: bridge.timeouts.stop, submitTimeout: bridge.timeouts.submit,
        onResult: (_, result) { if (!result.isAccepted) _ready.invalidate(grant); },
        onIdleRequired: (_) {}, onFailure: (_, __) => _ready.invalidate(grant));
      _sequencers[grant.id] = sequencer;
    }
    if (!bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
        state: state, preparations: preparations)) {
      throw StateError('Confirmed grant no longer matches the current ready context');
    }
    bridge.observeBindingState(visit: identity.visit, grant: grant, state: state);
    onReadyInstalled?.call();
  }

  void _invalidate(DevicePreparationIdentity identity, DeviceOutputGrant grant) {
    _sequencers.remove(grant.id)?.dispose();
    if (!bridge.invalidateReady(identity, grant) && preparations.isConfirmedGrant(identity, grant)) {
      preparations.cleanupTracker.release(grant);
    }
  }
}
