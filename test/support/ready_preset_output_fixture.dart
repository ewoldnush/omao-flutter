import 'package:omao_app/features/controller/application/services/controller_preset_output_participant.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/device/application/control/device_feature_signal_output.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

/// Shared ready Device target for Controller-preset tests.
///
/// It models Device having attached and granted the exact preset producer;
/// tests using it must still dispose [player] with their TestResources.
class ReadyPresetOutputFixture {
  ReadyPresetOutputFixture({
    this.logicalDeviceId = 'ios-peripheral-identifier',
    this.connectionSessionId = 41,
  }) : player = WaveformPlayerService(
         output: _FixtureOutput(logicalDeviceId, connectionSessionId),
       ) {
    participant = ControllerPresetOutputParticipant(
      target: DeviceSignalControlTarget(
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: connectionSessionId,
      ),
      output: _FixtureOutput(logicalDeviceId, connectionSessionId),
      player: player,
    )..onOutputGranted();
  }

  final String logicalDeviceId;
  final int connectionSessionId;
  final WaveformPlayerService player;
  late final ControllerPresetOutputParticipant participant;
}

class _FixtureOutput implements DeviceFeatureSignalOutput {
  const _FixtureOutput(this.id, this.session);
  final String id;
  final int session;
  @override
  DeviceOutputProducerId get producer => DeviceOutputProducerId('fixture');
  @override
  DeviceSignalControlTarget get target => DeviceSignalControlTarget(
    logicalDeviceId: id,
    connectionSessionId: session,
  );
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}
