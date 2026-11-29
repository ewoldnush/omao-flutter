import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';

void main() {
  test('controller.output-grant.preset-acquires-exact-target', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one',
      connectionSessionId: 7,
    );
    final actions = _RecordingActions();
    final player = WaveformPlayerService();
    final control = ControllerPresetOutputControl(
      actions: actions,
      targetAvailability:
          () => const DeviceTargetAvailable(
            target: target,
            product: OmaoProductId.omaoOne,
          ),
      player: player,
    );
    addTearDown(player.dispose);

    expect(await control.setEnabled(true), isTrue);
    expect(actions.acquisitions, [(target, DeviceOutputOwner.preset)]);
    expect(player.target, target);

    await control.setEnabled(false);
    expect(actions.released.single.target, target);
  });

  test('controller.output-grant.unavailable-target-does-not-acquire', () async {
    final actions = _RecordingActions();
    final player = WaveformPlayerService();
    final control = ControllerPresetOutputControl(
      actions: actions,
      targetAvailability:
          () => const DeviceTargetUnavailable(
            DeviceTargetUnavailableReason.deviceMissing,
          ),
      player: player,
    );
    addTearDown(player.dispose);

    expect(await control.setEnabled(true), isFalse);
    expect(actions.acquisitions, isEmpty);
    expect(player.target, isNull);
  });
}

class _RecordingActions implements DeviceControlActions {
  final acquisitions = <(DeviceSignalControlTarget, DeviceOutputOwner)>[];
  final released = <DeviceOutputGrant>[];
  final output = _RecordingOutput();

  @override
  Future<DeviceOutputGrantResult> acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  }) async {
    acquisitions.add((target, owner));
    return DeviceOutputGranted(
      DeviceOutputGrant.internal(
        id: DeviceOutputGrantId(),
        target: target,
        owner: owner,
        output: output,
      ),
    );
  }

  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async {
    released.add(grant);
  }
}

class _RecordingOutput implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}
