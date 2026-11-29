import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/resonance/application/control/resonance_device_control.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';

void main() {
  test('resonance.output-grant.acquires-selected-exact-target', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'mio',
      connectionSessionId: 4,
    );
    final actions = _RecordingActions();
    final output = ResonanceSignalOutputRouter();
    final intensities = <int>[];
    final control = DeviceResonanceControl(
      targetAvailability:
          () => const DeviceTargetAvailable(
            target: target,
            product: OmaoProductId.omaoMio,
          ),
      actions: actions,
      output: output,
      setSwingIntensity: intensities.add,
      setVibrationIntensity: intensities.add,
    );

    expect(await control.selectSynchronousResonance(), isTrue);
    expect(actions.acquisitions, [(target, DeviceOutputOwner.resonance)]);
    expect(control.setVibrationIntensity(120), isTrue);
    expect(intensities, [100]);
  });

  test(
    'resonance.output-grant.unavailable-target-does-not-acquire-or-mutate',
    () async {
      final actions = _RecordingActions();
      final intensities = <int>[];
      final control = DeviceResonanceControl(
        targetAvailability:
            () => const DeviceTargetUnavailable(
              DeviceTargetUnavailableReason.deviceMissing,
            ),
        actions: actions,
        output: ResonanceSignalOutputRouter(),
        setSwingIntensity: intensities.add,
        setVibrationIntensity: intensities.add,
      );

      expect(await control.selectSynchronousResonance(), isFalse);
      expect(control.setSwingIntensity(66), isFalse);
      expect(actions.acquisitions, isEmpty);
      expect(intensities, isEmpty);
    },
  );

  test(
    'device.resonance-control.unavailable-target.rejects-commands',
    () async {
      final actions = _RecordingActions();
      final intensities = <int>[];
      final control = DeviceResonanceControl(
        targetAvailability:
            () => const DeviceTargetUnavailable(
              DeviceTargetUnavailableReason.deviceMissing,
            ),
        actions: actions,
        output: ResonanceSignalOutputRouter(),
        setSwingIntensity: intensities.add,
        setVibrationIntensity: intensities.add,
      );

      expect(await control.selectSynchronousResonance(), isFalse);
      expect(control.setSwingIntensity(66), isFalse);
      expect(control.setVibrationIntensity(77), isFalse);
      expect(actions.acquisitions, isEmpty);
      expect(intensities, isEmpty);
    },
  );
}

class _RecordingActions implements DeviceControlActions {
  final acquisitions = <(DeviceSignalControlTarget, DeviceOutputOwner)>[];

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
        output: _Output(),
      ),
    );
  }

  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async {}
}

class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}
