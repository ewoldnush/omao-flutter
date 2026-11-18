import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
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
      _Output(target, DeviceOutputProducerId('preset')),
      _Output(target, DeviceOutputProducerId('resonance')),
      _Output(target, DeviceOutputProducerId('story')),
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
  });

  test('device.connection-catalog.exposes-read-only-projections', () {
    final catalog = DeviceConnectionFacts(DeviceConnectionStoreState());

    expect(catalog.devices, isEmpty);
    expect(catalog.readyOutputDevices, isEmpty);
    expect(catalog.selectedDevice, isNull);
    expect(catalog.currentTarget.isAvailable, isFalse);
    expect(catalog.deviceOf('unknown'), isNull);
  });

  test('device.usage-context.no-selection-returns-typed-unavailable', () {
    final context = DeviceUsageContext.fromSelectedDevice(null);

    expect(context.availability, DeviceUsageAvailability.noSelectedDevice);
    expect(context.isAttributable, isFalse);
    expect(context.logicalDeviceId, isNull);
  });

  test('device.usage-context.captures-selected-device-snapshot', () {
    final context = DeviceUsageContext.fromSelectedDevice(
      DeviceConnectionViewState.fromManagedConnection(
        BleManagedConnection(
          logicalDeviceId: 'one-logical',
          platformDeviceId: 'platform-one',
          identityType: BleLogicalDeviceIdentityType.platformDeviceId,
          connectionSessionId: 7,
          state: BleConnectionState.ready,
          displayName: 'ONE',
          isOutputAvailable: true,
          deviceInfo: const {},
          serialNumber: 'serial-one',
          connectionRecord: BleConnectionRecordContext(
            profileId: OmaoOneBleProfileConfiguration.profileId,
            connectionSessionId: 7,
            connectedAt: DateTime(2026),
          ),
        ),
      ),
    );

    expect(context.availability, DeviceUsageAvailability.available);
    expect(context.isAttributable, isTrue);
    expect(context.logicalDeviceId, 'one-logical');
    expect(context.product, OmaoProductId.omaoOne);
    expect(context.displayName, 'ONE');
    expect(context.connectionSessionId, 7);
    expect(context.platformDeviceId, 'platform-one');
    expect(context.serialNumber, 'serial-one');
  });
}

class _Output implements DeviceFeatureSignalOutput {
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
