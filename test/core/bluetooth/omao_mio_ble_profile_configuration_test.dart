import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';

void main() {
  group('core.bluetooth.mio-profile-configuration', () {
    test('maps-documented-services-and-characteristics', () {
      final profile = OmaoMioBleProfileConfiguration.profile;

      expect(profile.id, 'omao.single-motor.v1');
      expect(profile.modelName, 'OMAO-MIO');
      expect(
        profile.recoveryIdentityStrategy,
        BleRecoveryIdentityStrategy.serialNumber,
      );
      expect(
        profile
            .characteristicFor(BleCharacteristicRole.modelIdentity)
            ?.serviceUuid,
        OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
      );
      expect(
        profile
            .characteristicFor(BleCharacteristicRole.vibrationType)
            ?.characteristicUuid,
        '0000F222-0000-1000-8000-00805F9B34FB',
      );
      expect(
        profile
            .characteristicFor(BleCharacteristicRole.vibrationType)
            ?.serviceUuid,
        OmaoMioBleProfileConfiguration.statusServiceUuid,
      );
      expect(
        profile
            .characteristicFor(BleCharacteristicRole.signalWrite)
            ?.characteristicUuid,
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
      expect(
        profile
            .characteristicFor(BleCharacteristicRole.signalWrite)
            ?.supports(BleGattAccess.write),
        isTrue,
      );
      expect(
        profile.roleFor(
          serviceUuid: OmaoMioBleProfileConfiguration.autoShutdownServiceUuid,
          characteristicUuid: '0000F241-0000-1000-8000-00805F9B34FB',
        ),
        BleCharacteristicRole.remainingTime,
      );
      expect(
        profile.characteristicFor(BleCharacteristicRole.controlSource)?.access,
        containsAll({
          BleGattAccess.read,
          BleGattAccess.write,
          BleGattAccess.notify,
        }),
      );
    });

    test('uses-model-number-for-identification-not-legacy-vibration-type', () {
      final profile = OmaoMioBleProfileConfiguration.profile;

      expect(
        profile.matchRule.requiredServiceUuids,
        containsAll([
          OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
          OmaoMioBleProfileConfiguration.signalServiceUuid,
        ]),
      );
      expect(profile.matchRule.requiredServiceUuids, hasLength(2));
      expect(profile.matchRule.deviceNames, const <String>['OMAO-MIO']);
      expect(
        profile.matchRule.optionalServiceUuids,
        containsAll(<String>[
          OmaoMioBleProfileConfiguration.batteryServiceUuid,
          OmaoMioBleProfileConfiguration.gapServiceUuid,
          OmaoMioBleProfileConfiguration.validationServiceUuid,
          OmaoMioBleProfileConfiguration.statusServiceUuid,
          OmaoMioBleProfileConfiguration.autoShutdownServiceUuid,
          OmaoMioBleProfileConfiguration.controlSourceServiceUuid,
        ]),
      );
      expect(
        profile.matchRule.readExpectations.single.role,
        BleCharacteristicRole.modelIdentity,
      );
      expect(
        profile.matchRule.readExpectations.single.expectedValue,
        OmaoMioBleProfileConfiguration.modelIdentityValue,
      );
      expect(
        profile.roleFor(
          serviceUuid: OmaoMioBleProfileConfiguration.statusServiceUuid,
          characteristicUuid: '0000F221-0000-1000-8000-00805F9B34FB',
        ),
        isNull,
      );
      expect(
        profile
            .characteristicFor(BleCharacteristicRole.currentGear)
            ?.supports(BleGattAccess.notify),
        isFalse,
      );
      expect(
        profile.signalEndpoints.notifyCharacteristicUuid,
        '0000F320-0000-1000-8000-00805F9B34FB',
      );
    });

    test('covers-complete-documented-gatt-contract', () {
      final profile = OmaoMioBleProfileConfiguration.profile;
      final expected = <
        BleCharacteristicRole,
        ({
          String serviceUuid,
          String characteristicUuid,
          Set<BleGattAccess> access,
        })
      >{
        BleCharacteristicRole.modelIdentity: (
          serviceUuid:
              OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
          characteristicUuid: '00002A24-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read},
        ),
        BleCharacteristicRole.serialNumber: (
          serviceUuid:
              OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
          characteristicUuid: '00002A25-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read},
        ),
        BleCharacteristicRole.firmwareRevision: (
          serviceUuid:
              OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
          characteristicUuid: '00002A26-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read},
        ),
        BleCharacteristicRole.hardwareRevision: (
          serviceUuid:
              OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
          characteristicUuid: '00002A27-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read},
        ),
        BleCharacteristicRole.manufacturerName: (
          serviceUuid:
              OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
          characteristicUuid: '00002A29-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read},
        ),
        BleCharacteristicRole.batteryLevel: (
          serviceUuid: OmaoMioBleProfileConfiguration.batteryServiceUuid,
          characteristicUuid: '00002A19-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read, BleGattAccess.notify},
        ),
        BleCharacteristicRole.deviceName: (
          serviceUuid: OmaoMioBleProfileConfiguration.gapServiceUuid,
          characteristicUuid: '00002A00-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read, BleGattAccess.write},
        ),
        BleCharacteristicRole.factoryDate: (
          serviceUuid: OmaoMioBleProfileConfiguration.validationServiceUuid,
          characteristicUuid: '0000F201-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read},
        ),
        BleCharacteristicRole.factoryCode: (
          serviceUuid: OmaoMioBleProfileConfiguration.validationServiceUuid,
          characteristicUuid: '0000F202-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read},
        ),
        BleCharacteristicRole.currentGear: (
          serviceUuid: OmaoMioBleProfileConfiguration.statusServiceUuid,
          characteristicUuid: '0000F220-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read},
        ),
        BleCharacteristicRole.vibrationType: (
          serviceUuid: OmaoMioBleProfileConfiguration.statusServiceUuid,
          characteristicUuid: '0000F222-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read, BleGattAccess.notify},
        ),
        BleCharacteristicRole.signalWrite: (
          serviceUuid: OmaoMioBleProfileConfiguration.signalServiceUuid,
          characteristicUuid: '0000F320-0000-1000-8000-00805F9B34FB',
          access: {
            BleGattAccess.read,
            BleGattAccess.write,
            BleGattAccess.notify,
          },
        ),
        BleCharacteristicRole.standbyTimeout: (
          serviceUuid: OmaoMioBleProfileConfiguration.autoShutdownServiceUuid,
          characteristicUuid: '0000F240-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read, BleGattAccess.write},
        ),
        BleCharacteristicRole.remainingTime: (
          serviceUuid: OmaoMioBleProfileConfiguration.autoShutdownServiceUuid,
          characteristicUuid: '0000F241-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.read, BleGattAccess.notify},
        ),
        BleCharacteristicRole.resetStandbyTimer: (
          serviceUuid: OmaoMioBleProfileConfiguration.autoShutdownServiceUuid,
          characteristicUuid: '0000F242-0000-1000-8000-00805F9B34FB',
          access: {BleGattAccess.write},
        ),
        BleCharacteristicRole.controlSource: (
          serviceUuid: OmaoMioBleProfileConfiguration.controlSourceServiceUuid,
          characteristicUuid: '0000F260-0000-1000-8000-00805F9B34FB',
          access: {
            BleGattAccess.read,
            BleGattAccess.write,
            BleGattAccess.notify,
          },
        ),
      };

      expect(profile.characteristics.keys, unorderedEquals(expected.keys));
      for (final entry in expected.entries) {
        final actual = profile.characteristicFor(entry.key);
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
    });
  });
}
