import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/profiles/single_motor_ble_device_profile.dart';

void main() {
  group('core.bluetooth.device-profile', () {
    test('legacy-dual-motor.preserves-endpoints-and-frame', () {
      final profile = LegacyDualMotorBleDeviceProfile();

      expect(profile.id, LegacyDualMotorBleDeviceProfile.profileId);
      expect(
        profile.signalEndpoints.serviceUuid,
        '0000F004-0000-1000-8000-00805F9B34FB',
      );
      expect(
        profile.signalEndpoints.writeCharacteristicUuid,
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
      expect(
        profile.signalEndpoints.notifyCharacteristicUuid,
        '0000F220-0000-1000-8000-00805F9B34FB',
      );
      expect(
        profile.encodeSignal(
          const BleSignal(
            swing: 26,
            vibration: 58,
            source: SignalSource.preset,
          ),
        ),
        Uint8List.fromList([26, 58, 0, 200, 0]),
      );
    });

    test('single-motor.projects-vibration-input', () {
      SingleMotorBleCommand? received;
      final profile = SingleMotorBleDeviceProfile(
        id: 'omao.single-motor.pending-protocol',
        signalEndpoints: const BleSignalEndpoints(
          serviceUuid: 'service',
          writeCharacteristicUuid: 'write',
        ),
        commandEncoder: (command) {
          received = command;
          return Uint8List.fromList([0x01, command.level]);
        },
      );

      final payload = profile.encodeSignal(
        const BleSignal(
          swing: 22,
          vibration: 61,
          source: SignalSource.story,
          durationMs: 320,
          delayMs: 7,
        ),
      );

      expect(payload, Uint8List.fromList([0x01, 61]));
      expect(received?.level, 61);
      expect(received?.source, SignalSource.story);
      expect(received?.durationMs, 320);
      expect(received?.delayMs, 7);
    });

    test('single-motor.projects-swing-input-and-clamps-level', () {
      SingleMotorBleCommand? received;
      final profile = SingleMotorBleDeviceProfile(
        id: 'omao.single-motor.swing-input',
        signalEndpoints: const BleSignalEndpoints(
          serviceUuid: 'service',
          writeCharacteristicUuid: 'write',
        ),
        input: SingleMotorSignalInput.swing,
        commandEncoder: (command) {
          received = command;
          return Uint8List.fromList([command.level]);
        },
      );

      profile.encodeSignal(
        const BleSignal(swing: 160, vibration: 20, source: SignalSource.preset),
      );

      expect(received?.level, 100);
    });
  });
}
