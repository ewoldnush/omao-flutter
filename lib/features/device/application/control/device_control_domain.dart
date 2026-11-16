import 'dart:async';

import '../../../../core/bluetooth/ble_device_output_router.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/story_output_lease_binding.dart';
import '../../../resonance/application/services/signal_sync_service.dart';
import 'device_resonance_signal_output.dart';
import 'device_session_signal_output_port.dart';
import 'device_signal_control_registry.dart';
import 'signal_arbitration_policy.dart';
import 'signal_control_coordinator.dart';

/// Runtime-owned producers and arbitration for one exact device Session.
///
/// A domain is deliberately keyed by both the stable logical id and the
/// physical connection generation. It must be discarded on reconnect: a new
/// GATT Session receives a new domain and can never inherit an old lease.
class DeviceControlDomain {
  DeviceControlDomain({
    required this.target,
    required BleDeviceOutputRouter router,
    required Duration Function() getPlaybackPosition,
    StoryOutputLeaseBinding? storyLeaseBinding,
  }) : arbitrator = BleSignalArbitrator.forRouter(router) {
    arbitrator.replaceOutputTargets(<BleDeviceOutputTarget>[
      BleDeviceOutputTarget(
        logicalDeviceId: target.logicalDeviceId,
        connectionSessionId: target.connectionSessionId,
      ),
    ]);
    outputPort = DeviceSessionSignalOutputPort(
      target: target,
      arbitrator: arbitrator,
    );
    resonanceOutput = DeviceResonanceSignalOutputAdapter(arbitrator);
    resonanceProducer = SignalSyncService(
      output: resonanceOutput,
      getPosition: getPlaybackPosition,
    );
    this.storyLeaseBinding = storyLeaseBinding ?? StoryOutputLeaseBinding();
    coordinator = SignalControlCoordinator(
      arbitrator: arbitrator,
      policy: const SignalArbitrationPolicy(),
      capability: const DeviceOutputCapability(),
      stopPreset:
          () => outputPort.stopProducer(
            DeviceSessionSignalOutputPort.presetProducer,
          ),
      stopResonance: resonanceProducer.stop,
      clearPreset:
          () => outputPort.stopProducer(
            DeviceSessionSignalOutputPort.presetProducer,
          ),
      clearResonance: resonanceProducer.stop,
      bindPresetLease:
          (lease) => outputPort.bindLease(
            DeviceSessionSignalOutputPort.presetProducer,
            lease,
          ),
      bindResonanceLease: resonanceOutput.bindLease,
      bindStoryLease: this.storyLeaseBinding.update,
    );
  }

  final DeviceSignalControlTarget target;
  final BleSignalArbitrator arbitrator;
  late final DeviceSessionSignalOutputPort outputPort;
  late final SignalSyncService resonanceProducer;
  late final DeviceResonanceSignalOutputAdapter resonanceOutput;
  late final StoryOutputLeaseBinding storyLeaseBinding;
  late final SignalControlCoordinator coordinator;

  void activateSessionOutput({required int sessionGeneration}) {
    arbitrator.activateSessionOutput(sessionGeneration: sessionGeneration);
  }

  Future<void> terminateSessionOutput() async {
    await arbitrator.terminateSessionOutput();
    coordinator.revokeOutput();
  }

  void dispose() {
    // [terminateSessionOutput] synchronously closes the arbitrator's lease
    // gate before its target-scoped safety stop awaits the Router. Do not let
    // a removed domain keep a still-valid lease during that asynchronous stop.
    unawaited(terminateSessionOutput());
    outputPort.dispose();
    resonanceProducer.dispose();
    arbitrator.dispose();
  }
}
