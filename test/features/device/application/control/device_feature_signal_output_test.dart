import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/connection/device_usage_context.dart';
import 'package:omao_app/features/device/application/control/device_feature_signal_output.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

void main() {
  test('device.feature-output.contracts.expose-target-bound-frames', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'device-1',
      connectionSessionId: 2,
    );
    final outputs = <DeviceFeatureSignalOutput>[
      _PresetOutput(target),
      _ResonanceOutput(target),
      _StoryOutput(target),
    ];

    for (final output in outputs) {
      expect(output.target, target);
      expect(output.producer.value, isNotEmpty);
      expect(
        (await output.submit(DeviceSignalFrame(levels: const {}))).isAccepted,
        isTrue,
      );
      expect((await output.submitIdle()).isAccepted, isTrue);
    }
    await (outputs.last as DeviceStorySignalOutput).prepare();
  });

  test('device.connection-catalog.exposes-read-only-projections', () {
    final catalog = DeviceConnectionFacts(DeviceConnectionStoreState());

    expect(catalog.devices, isEmpty);
    expect(catalog.readyOutputDevices, isEmpty);
    expect(catalog.selectedDevice, isNull);
    expect(catalog.currentTarget.isAvailable, isFalse);
    expect(catalog.deviceOf('unknown'), isNull);
  });

  test('device.usage-context.captures-selected-device-snapshot', () {
    final context = DeviceUsageContext.fromSelectedDevice(null);

    expect(context.availability, DeviceUsageAvailability.noSelectedDevice);
    expect(context.isAttributable, isFalse);
    expect(context.logicalDeviceId, isNull);
  });
}

abstract class _Output implements DeviceFeatureSignalOutput {
  _Output(this.target, this.producer);

  @override
  final DeviceSignalControlTarget target;

  @override
  final DeviceOutputProducerId producer;

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

class _PresetOutput extends _Output implements DevicePresetSignalOutput {
  _PresetOutput(DeviceSignalControlTarget target)
    : super(target, DeviceOutputProducerId('preset'));
}

class _ResonanceOutput extends _Output implements DeviceResonanceSignalOutput {
  _ResonanceOutput(DeviceSignalControlTarget target)
    : super(target, DeviceOutputProducerId('resonance'));
}

class _StoryOutput extends _Output implements DeviceStorySignalOutput {
  _StoryOutput(DeviceSignalControlTarget target)
    : super(target, DeviceOutputProducerId('story'));

  @override
  Future<void> prepare() async {}
}
