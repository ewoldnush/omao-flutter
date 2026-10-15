import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';

void main() {
  group('core.bluetooth.device-output-encoder', () {
    test('legacy-profile.returns-transport-ready-output', () {
      final encoder = BleDeviceOutputEncoder(LegacyDualMotorBleDeviceProfile());

      final output = encoder.encode(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 26,
            DeviceSignalOutput.vibration: 58,
          },
        ),
      );

      expect(output.profileId, LegacyDualMotorBleDeviceProfile.profileId);
      expect(
        output.signalEndpoints.writeCharacteristicUuid,
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
      expect(output.payload, Uint8List.fromList([26, 58, 0, 200, 0]));
    });

    test('custom-profile.uses-configured-identity-and-write-endpoint', () {
      final encoder = BleDeviceOutputEncoder(
        LegacyDualMotorBleDeviceProfile(
          configuration: BleDeviceProfileConfig(
            id: 'omao.dual-motor.variant-a',
            modelName: 'Variant A',
            signalEndpoints: const BleSignalEndpoints(
              serviceUuid: 'variant-service',
              writeCharacteristicUuid: 'variant-write',
              notifyCharacteristicUuid: 'variant-notify',
            ),
          ),
        ),
      );

      final output = encoder.encode(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 26,
            DeviceSignalOutput.vibration: 58,
          },
        ),
      );

      expect(output.profileId, 'omao.dual-motor.variant-a');
      expect(output.signalEndpoints.writeCharacteristicUuid, 'variant-write');
      expect(output.payload, Uint8List.fromList([26, 58, 0, 200, 0]));
    });
  });
}
