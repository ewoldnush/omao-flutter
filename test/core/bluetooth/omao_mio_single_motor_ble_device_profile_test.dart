import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_single_motor_ble_device_profile.dart';

void main() {
  group('core.bluetooth.mio-single-motor-profile', () {
    test('strength.uses-observed-f320-frame-layout', () {
      final profile = OmaoMioSingleMotorBleDeviceProfile();

      expect(profile.id, OmaoMioBleProfileConfiguration.profileId);
      expect(
        profile.configuration,
        same(OmaoMioBleProfileConfiguration.profile),
      );
      expect(
        profile.signalFrameEncoder.encode(
          DeviceSignal(
            levels: const <DeviceSignalOutput, int>{
              DeviceSignalOutput.swing: 99,
              DeviceSignalOutput.vibration: 58,
            },
          ),
        ),
        Uint8List.fromList(<int>[0, 58, 0, 200, 0]),
      );
    });

    test('strength.clamps-timing-and-keeps-idle-frame-safe', () {
      const encoder = OmaoMioSingleMotorSignalFrameEncoder();

      expect(
        encoder.encode(
          DeviceSignal(
            levels: const <DeviceSignalOutput, int>{
              DeviceSignalOutput.vibration: 100,
            },
            durationMs: 0xFFFF,
            delayMs: 101,
          ),
        ),
        Uint8List.fromList(<int>[0, 100, 0xEA, 0x60, 100]),
      );
      expect(
        encoder.encode(DeviceSignal(levels: const <DeviceSignalOutput, int>{})),
        Uint8List.fromList(<int>[0, 0, 0, 200, 0]),
      );
    });

    test('output.exposes-confirmed-f320-endpoint-with-strength-frame', () {
      final output = BleDeviceOutputEncoder(
        OmaoMioSingleMotorBleDeviceProfile(),
      ).encode(
        DeviceSignal(
          levels: const <DeviceSignalOutput, int>{
            DeviceSignalOutput.vibration: 42,
          },
        ),
      );

      expect(output.profileId, OmaoMioBleProfileConfiguration.profileId);
      expect(
        output.signalEndpoints.serviceUuid,
        OmaoMioBleProfileConfiguration.signalServiceUuid,
      );
      expect(
        output.signalEndpoints.writeCharacteristicUuid,
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
      expect(output.payload, Uint8List.fromList(<int>[0, 42, 0, 200, 0]));
    });
  });
}
