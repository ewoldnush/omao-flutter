import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/single_motor_ble_device_profile.dart';

void main() {
  group('core.bluetooth.device-profile', () {
    test('legacy-dual-motor.preserves-endpoints-and-frame', () {
      final profile = LegacyDualMotorBleDeviceProfile();

      expect(profile.id, LegacyDualMotorBleDeviceProfile.profileId);
      expect(
        profile.configuration,
        same(OmaoOneBleProfileConfiguration.profile),
      );
      expect(profile.configuration.modelName, 'OMAO Legacy Dual Motor');
      expect(
        profile.configuration.recoveryIdentityStrategy,
        BleRecoveryIdentityStrategy.platformDeviceId,
      );
      expect(profile.configuration.matchRule.deviceNames, ['OMAO-ONE']);
      expect(
        profile.configuration.matchRule.readExpectations.single.role,
        BleCharacteristicRole.modelIdentity,
      );
      expect(
        profile.configuration.matchRule.readExpectations.single.expectedValue,
        OmaoOneBleProfileConfiguration.modelIdentityValue,
      );
      expect(profile.configuration.matchRule.manufacturerId, isNull);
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
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
      expect(
        profile.signalFrameEncoder.encode(
          DeviceSignal(
            levels: const {
              DeviceSignalOutput.swing: 26,
              DeviceSignalOutput.vibration: 58,
            },
          ),
        ),
        Uint8List.fromList([26, 58, 0, 200, 0]),
      );
    });

    test('legacy-dual-motor.matches-fixed-wire-byte-baselines', () {
      final profile = LegacyDualMotorBleDeviceProfile();
      final cases = <({DeviceSignal signal, List<int> bytes})>[
        (signal: DeviceSignal(levels: const {}), bytes: <int>[0, 0, 0, 200, 0]),
        (
          signal: DeviceSignal(
            levels: const {
              DeviceSignalOutput.swing: 26,
              DeviceSignalOutput.vibration: 58,
            },
          ),
          bytes: <int>[26, 58, 0, 200, 0],
        ),
        (
          signal: DeviceSignal(
            levels: const {
              DeviceSignalOutput.swing: 100,
              DeviceSignalOutput.vibration: 1,
            },
            durationMs: 0x1234,
            delayMs: 100,
          ),
          bytes: <int>[100, 1, 0x12, 0x34, 100],
        ),
        (
          signal: DeviceSignal(
            levels: const {
              DeviceSignalOutput.swing: -1,
              DeviceSignalOutput.vibration: 101,
            },
            durationMs: -1,
            delayMs: 101,
          ),
          bytes: <int>[0, 100, 0, 0, 100],
        ),
        (
          signal: DeviceSignal(
            levels: const {DeviceSignalOutput.swing: 44},
            durationMs: 0x1FFFF,
            delayMs: 42,
          ),
          bytes: <int>[44, 0, 0xFF, 0xFF, 42],
        ),
      ];

      for (final entry in cases) {
        expect(profile.signalFrameEncoder.encode(entry.signal), entry.bytes);
      }
    });

    test('gatt-semantics.resolves-roles-and-signal-endpoints', () {
      final configuration = OmaoOneBleProfileConfiguration.profile;

      expect(
        configuration
            .characteristicFor(BleCharacteristicRole.signalWrite)
            ?.characteristicUuid,
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
      expect(
        configuration
            .characteristicFor(BleCharacteristicRole.signalWrite)
            ?.supports(BleGattAccess.write),
        isTrue,
      );
      expect(
        configuration.roleFor(
          serviceUuid: '0000180F-0000-1000-8000-00805F9B34FB',
          characteristicUuid: '00002a19-0000-1000-8000-00805f9b34fb',
        ),
        BleCharacteristicRole.batteryLevel,
      );
      expect(
        configuration.roleFor(
          serviceUuid: '0000F005-0000-1000-8000-00805F9B34FB',
          characteristicUuid: '0000F241-0000-1000-8000-00805F9B34FB',
        ),
        BleCharacteristicRole.remainingTime,
      );
      expect(
        configuration.signalEndpoints.writeCharacteristicUuid,
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
      expect(
        configuration.signalEndpoints.notifyCharacteristicUuid,
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
      expect(
        configuration.roleFor(
          serviceUuid: '0000F001-0000-1000-8000-00805F9B34FB',
          characteristicUuid: '0000F221-0000-1000-8000-00805F9B34FB',
        ),
        BleCharacteristicRole.vibrationType,
      );
      expect(
        configuration.roleFor(
          serviceUuid: '0000F001-0000-1000-8000-00805F9B34FB',
          characteristicUuid: '0000F222-0000-1000-8000-00805F9B34FB',
        ),
        isNull,
      );
      expect(
        configuration.roleFor(characteristicUuid: 'unknown-characteristic'),
        isNull,
      );
    });

    test('gatt-semantics.rejects-service-mismatch', () {
      final configuration = OmaoOneBleProfileConfiguration.profile;

      expect(
        configuration.roleFor(
          serviceUuid: '0000F004-0000-1000-8000-00805F9B34FB',
          characteristicUuid: '0000F241-0000-1000-8000-00805F9B34FB',
        ),
        isNull,
      );
    });

    test('gatt-semantics.prefers-explicit-signal-notify', () {
      final explicitNotify = BleDeviceProfileConfig(
        id: 'explicit-notify',
        modelName: 'Explicit Notify',
        signalEndpoints: const BleSignalEndpoints(
          serviceUuid: 'service',
          writeCharacteristicUuid: 'write',
          notifyCharacteristicUuid: 'separate-notify',
        ),
      );
      final writeNotifyFallback = BleDeviceProfileConfig(
        id: 'write-notify',
        modelName: 'Write Notify',
        characteristics: {
          BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
            serviceUuid: 'service',
            characteristicUuid: 'write-and-notify',
            access: const {BleGattAccess.write, BleGattAccess.notify},
          ),
        },
      );

      expect(
        explicitNotify.signalEndpoints.notifyCharacteristicUuid,
        'separate-notify',
      );
      expect(
        writeNotifyFallback.signalEndpoints.notifyCharacteristicUuid,
        'write-and-notify',
      );
    });

    test('gatt-semantics.rejects-invalid-signal-write-definition', () {
      expect(
        () => BleDeviceProfileConfig(
          id: 'invalid',
          modelName: 'Invalid',
          characteristics: {
            BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
              characteristicUuid: 'write',
              access: const {BleGattAccess.read},
            ),
          },
        ),
        throwsArgumentError,
      );
    });

    test('identity-strategy.serial-number-requires-readable-serial-role', () {
      expect(
        () => BleDeviceProfileConfig(
          id: 'serial-without-role',
          modelName: 'Serial without role',
          recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: 'service',
            writeCharacteristicUuid: 'write',
          ),
        ),
        throwsArgumentError,
      );

      final configuration = BleDeviceProfileConfig(
        id: 'serial-identity',
        modelName: 'Serial identity',
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        characteristics: {
          BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
            serviceUuid: 'service',
            characteristicUuid: 'write',
            access: const {BleGattAccess.write},
          ),
          BleCharacteristicRole.serialNumber: BleCharacteristicDefinition(
            serviceUuid: 'device-information',
            characteristicUuid: 'serial',
            access: const {BleGattAccess.read},
          ),
        },
      );

      expect(
        configuration.recoveryIdentityStrategy,
        BleRecoveryIdentityStrategy.serialNumber,
      );
    });

    test('gatt-semantics.isolated-from-input-mutation', () {
      final access = <BleGattAccess>{BleGattAccess.write};
      final characteristics =
          <BleCharacteristicRole, BleCharacteristicDefinition>{
            BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
              serviceUuid: 'service',
              characteristicUuid: 'write',
              access: access,
              required: true,
            ),
          };
      final configuration = BleDeviceProfileConfig(
        id: 'isolated-gatt-map',
        modelName: 'Isolated GATT Map',
        characteristics: characteristics,
      );

      access.clear();
      characteristics.clear();

      expect(
        configuration
            .characteristicFor(BleCharacteristicRole.signalWrite)
            ?.supports(BleGattAccess.write),
        isTrue,
      );
      expect(
        () => configuration.characteristics.clear(),
        throwsUnsupportedError,
      );
    });

    test('variant-configuration.exposes-identity-and-endpoints', () {
      final profile = LegacyDualMotorBleDeviceProfile(
        configuration: BleDeviceProfileConfig(
          id: 'omao.dual-motor.variant-a',
          modelName: 'OMAO Dual Motor Variant A',
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: 'variant-service',
            writeCharacteristicUuid: 'variant-write',
            notifyCharacteristicUuid: 'variant-notify',
          ),
        ),
      );

      expect(profile.id, 'omao.dual-motor.variant-a');
      expect(profile.configuration.modelName, 'OMAO Dual Motor Variant A');
      expect(profile.signalEndpoints.serviceUuid, 'variant-service');
      expect(profile.signalEndpoints.writeCharacteristicUuid, 'variant-write');
      expect(
        profile.signalEndpoints.notifyCharacteristicUuid,
        'variant-notify',
      );
    });

    test('match-rule.retains-identification-constraints', () {
      final expectation = BleCharacteristicReadExpectation(
        serviceUuid: 'required-service',
        characteristicUuid: 'model-characteristic',
        expectedValue: [0xAB, 0xCD],
      );
      final configuration = BleDeviceProfileConfig(
        id: 'omao.model.variant-a',
        modelName: 'Variant A',
        signalEndpoints: const BleSignalEndpoints(
          serviceUuid: 'service',
          writeCharacteristicUuid: 'write',
        ),
        matchRule: BleDeviceMatchRule(
          namePrefixes: ['OMAO-A'],
          manufacturerId: 511,
          manufacturerDataPrefix: [0x01, 0x02],
          requiredServiceUuids: ['required-service'],
          optionalServiceUuids: ['optional-service'],
          readExpectations: [expectation],
        ),
      );

      expect(configuration.matchRule.namePrefixes, ['OMAO-A']);
      expect(configuration.matchRule.manufacturerId, 511);
      expect(configuration.matchRule.manufacturerDataPrefix, [0x01, 0x02]);
      expect(configuration.matchRule.requiredServiceUuids, [
        'required-service',
      ]);
      expect(configuration.matchRule.optionalServiceUuids, [
        'optional-service',
      ]);
      expect(configuration.matchRule.readExpectations, [expectation]);
      expect(expectation.expectedValue, [0xAB, 0xCD]);
    });

    test('gatt-semantics.read-expectation-requires-complete-location', () {
      expect(
        () => BleCharacteristicReadExpectation(
          serviceUuid: 'service',
          expectedValue: [1],
        ),
        throwsArgumentError,
      );
      expect(
        () => BleCharacteristicReadExpectation(
          characteristicUuid: 'characteristic',
          expectedValue: [1],
        ),
        throwsArgumentError,
      );
      expect(
        () => BleCharacteristicReadExpectation(
          role: BleCharacteristicRole.modelIdentity,
          serviceUuid: 'service',
          characteristicUuid: 'characteristic',
          expectedValue: [1],
        ),
        throwsArgumentError,
      );
    });

    test('configuration.isolated-from-input-mutation', () {
      final prefixes = <String>['OMAO-A'];
      final optionalServices = <String>['optional-service'];
      final expectedValue = <int>[0x01];
      final expectation = BleCharacteristicReadExpectation(
        serviceUuid: 'service',
        characteristicUuid: 'model-characteristic',
        expectedValue: expectedValue,
      );
      final configuration = BleDeviceProfileConfig(
        id: 'omao.model.variant-a',
        modelName: 'Variant A',
        signalEndpoints: const BleSignalEndpoints(
          serviceUuid: 'service',
          writeCharacteristicUuid: 'write',
        ),
        matchRule: BleDeviceMatchRule(
          namePrefixes: prefixes,
          optionalServiceUuids: optionalServices,
          readExpectations: [expectation],
        ),
      );

      prefixes.add('OMAO-B');
      optionalServices.add('another-optional-service');
      expectedValue[0] = 0x02;

      expect(configuration.matchRule.namePrefixes, ['OMAO-A']);
      expect(configuration.matchRule.optionalServiceUuids, [
        'optional-service',
      ]);
      expect(configuration.matchRule.readExpectations.single.expectedValue, [
        0x01,
      ]);
      expect(
        () => configuration.matchRule.namePrefixes.add('OMAO-C'),
        throwsUnsupportedError,
      );
      expect(
        () => configuration.matchRule.optionalServiceUuids.add('other'),
        throwsUnsupportedError,
      );
      expect(() => expectation.expectedValue.add(0x03), throwsUnsupportedError);
    });

    test('single-motor.projects-vibration-input', () {
      SingleMotorBleCommand? received;
      final profile = SingleMotorBleDeviceProfile(
        singleMotorConfiguration: SingleMotorBleDeviceProfileConfig(
          profile: BleDeviceProfileConfig(
            id: 'omao.single-motor.pending-protocol',
            modelName: 'Pending Single Motor',
            signalEndpoints: const BleSignalEndpoints(
              serviceUuid: 'service',
              writeCharacteristicUuid: 'write',
            ),
          ),
        ),
        commandEncoder: (command) {
          received = command;
          return Uint8List.fromList([0x01, command.level]);
        },
      );

      final payload = profile.signalFrameEncoder.encode(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 22,
            DeviceSignalOutput.vibration: 61,
          },
          durationMs: 320,
          delayMs: 7,
        ),
      );

      expect(payload, Uint8List.fromList([0x01, 61]));
      expect(profile.id, 'omao.single-motor.pending-protocol');
      expect(profile.configuration.modelName, 'Pending Single Motor');
      expect(received?.level, 61);
      expect(received?.durationMs, 320);
      expect(received?.delayMs, 7);
    });

    test('single-motor.projects-swing-input-and-clamps-level', () {
      SingleMotorBleCommand? received;
      final profile = SingleMotorBleDeviceProfile(
        singleMotorConfiguration: SingleMotorBleDeviceProfileConfig(
          profile: BleDeviceProfileConfig(
            id: 'omao.single-motor.swing-input',
            modelName: 'Swing Input Single Motor',
            signalEndpoints: const BleSignalEndpoints(
              serviceUuid: 'service',
              writeCharacteristicUuid: 'write',
            ),
          ),
          input: DeviceSignalOutput.swing,
        ),
        commandEncoder: (command) {
          received = command;
          return Uint8List.fromList([command.level]);
        },
      );

      profile.signalFrameEncoder.encode(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 160,
            DeviceSignalOutput.vibration: 20,
          },
        ),
      );

      expect(received?.level, 100);
    });

    test(
      'one-profile-configuration.covers-complete-documented-gatt-contract',
      () {
        final configuration = OmaoOneBleProfileConfiguration.profile;
        final expected = <
          BleCharacteristicRole,
          ({
            String serviceUuid,
            String characteristicUuid,
            Set<BleGattAccess> access,
          })
        >{
          BleCharacteristicRole.modelIdentity: (
            serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '00002A24-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleCharacteristicRole.serialNumber: (
            serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '00002A25-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleCharacteristicRole.firmwareRevision: (
            serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '00002A26-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleCharacteristicRole.hardwareRevision: (
            serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '00002A27-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleCharacteristicRole.manufacturerName: (
            serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '00002A29-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleCharacteristicRole.batteryLevel: (
            serviceUuid: '0000180F-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '00002A19-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read, BleGattAccess.notify},
          ),
          BleCharacteristicRole.deviceName: (
            serviceUuid: '00001800-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '00002A00-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read, BleGattAccess.write},
          ),
          BleCharacteristicRole.factoryDate: (
            serviceUuid: '0000F000-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F201-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleCharacteristicRole.factoryCode: (
            serviceUuid: '0000F000-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F202-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleCharacteristicRole.currentGear: (
            serviceUuid: '0000F001-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F220-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleCharacteristicRole.vibrationType: (
            serviceUuid: '0000F001-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F221-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read, BleGattAccess.notify},
          ),
          BleCharacteristicRole.signalWrite: (
            serviceUuid: '0000F004-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F320-0000-1000-8000-00805F9B34FB',
            access: {
              BleGattAccess.read,
              BleGattAccess.write,
              BleGattAccess.notify,
            },
          ),
          BleCharacteristicRole.standbyTimeout: (
            serviceUuid: '0000F005-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F240-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read, BleGattAccess.write},
          ),
          BleCharacteristicRole.remainingTime: (
            serviceUuid: '0000F005-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F241-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read, BleGattAccess.notify},
          ),
          BleCharacteristicRole.resetStandbyTimer: (
            serviceUuid: '0000F005-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F242-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.write},
          ),
          BleCharacteristicRole.controlSource: (
            serviceUuid: '0000F006-0000-1000-8000-00805F9B34FB',
            characteristicUuid: '0000F260-0000-1000-8000-00805F9B34FB',
            access: {
              BleGattAccess.read,
              BleGattAccess.write,
              BleGattAccess.notify,
            },
          ),
        };

        expect(
          configuration.characteristics.keys,
          unorderedEquals(expected.keys),
        );
        for (final entry in expected.entries) {
          final actual = configuration.characteristicFor(entry.key);
          expect(
            actual?.serviceUuid,
            entry.value.serviceUuid,
            reason: '${entry.key} service',
          );
          expect(
            actual?.characteristicUuid,
            entry.value.characteristicUuid,
            reason: '${entry.key} characteristic',
          );
          expect(
            actual?.access,
            entry.value.access,
            reason: '${entry.key} access',
          );
        }
      },
    );
  });
}
