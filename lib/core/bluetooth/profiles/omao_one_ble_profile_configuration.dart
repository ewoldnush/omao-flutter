import '../ble_device_profile.dart';

/// GATT metadata and identification rules for the legacy dual-motor OMAO One.
///
/// This configuration deliberately contains no frame codec. The companion
/// [LegacyDualMotorBleDeviceProfile] supplies the legacy five-byte encoder.
class OmaoOneBleProfileConfiguration {
  OmaoOneBleProfileConfiguration._();

  static const profileId = 'omao.dual-motor.legacy-v1';
  // UTF-8 bytes of the model string "DVS251NRWWST".
  static const modelIdentityValue = <int>[
    0x44,
    0x56,
    0x53,
    0x32,
    0x35,
    0x31,
    0x4E,
    0x52,
    0x57,
    0x57,
    0x53,
    0x54,
  ];
  static const deviceInformationServiceUuid =
      '0000180A-0000-1000-8000-00805F9B34FB';
  static const batteryServiceUuid = '0000180F-0000-1000-8000-00805F9B34FB';
  static const gapServiceUuid = '00001800-0000-1000-8000-00805F9B34FB';
  static const validationServiceUuid = '0000F000-0000-1000-8000-00805F9B34FB';
  static const statusServiceUuid = '0000F001-0000-1000-8000-00805F9B34FB';
  static const signalServiceUuid = '0000F004-0000-1000-8000-00805F9B34FB';
  static const autoShutdownServiceUuid = '0000F005-0000-1000-8000-00805F9B34FB';
  static const controlSourceServiceUuid =
      '0000F006-0000-1000-8000-00805F9B34FB';

  static const targetDeviceNames = <String>['OMAO-ONE'];

  static final profile = BleDeviceProfileConfig(
    id: profileId,
    modelName: 'OMAO Legacy Dual Motor',
    recoveryIdentityStrategy: BleRecoveryIdentityStrategy.platformDeviceId,
    characteristics: {
      BleCharacteristicRole.modelIdentity: BleCharacteristicDefinition(
        serviceUuid: deviceInformationServiceUuid,
        characteristicUuid: '00002A24-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
        required: true,
      ),
      BleCharacteristicRole.serialNumber: BleCharacteristicDefinition(
        serviceUuid: deviceInformationServiceUuid,
        characteristicUuid: '00002A25-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
        required: true,
      ),
      BleCharacteristicRole.firmwareRevision: BleCharacteristicDefinition(
        serviceUuid: deviceInformationServiceUuid,
        characteristicUuid: '00002A26-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.hardwareRevision: BleCharacteristicDefinition(
        serviceUuid: deviceInformationServiceUuid,
        characteristicUuid: '00002A27-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.manufacturerName: BleCharacteristicDefinition(
        serviceUuid: deviceInformationServiceUuid,
        characteristicUuid: '00002A29-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.batteryLevel: BleCharacteristicDefinition(
        serviceUuid: batteryServiceUuid,
        characteristicUuid: '00002A19-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read, BleGattAccess.notify},
        required: true,
      ),
      BleCharacteristicRole.deviceName: BleCharacteristicDefinition(
        serviceUuid: gapServiceUuid,
        characteristicUuid: '00002A00-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read, BleGattAccess.write},
      ),
      BleCharacteristicRole.factoryDate: BleCharacteristicDefinition(
        serviceUuid: validationServiceUuid,
        characteristicUuid: '0000F201-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.factoryCode: BleCharacteristicDefinition(
        serviceUuid: validationServiceUuid,
        characteristicUuid: '0000F202-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.currentGear: BleCharacteristicDefinition(
        serviceUuid: statusServiceUuid,
        characteristicUuid: '0000F220-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.vibrationType: BleCharacteristicDefinition(
        serviceUuid: statusServiceUuid,
        characteristicUuid: '0000F221-0000-1000-8000-00805F9B34FB',
        // Production OMAO-ONE hardware exposes F221 as readable but without
        // a CCCD. Advertising it as notify makes Android reject subscription.
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
        serviceUuid: signalServiceUuid,
        characteristicUuid: '0000F320-0000-1000-8000-00805F9B34FB',
        access: const {
          BleGattAccess.read,
          BleGattAccess.write,
          BleGattAccess.notify,
        },
        required: true,
      ),
      BleCharacteristicRole.standbyTimeout: BleCharacteristicDefinition(
        serviceUuid: autoShutdownServiceUuid,
        characteristicUuid: '0000F240-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read, BleGattAccess.write},
      ),
      BleCharacteristicRole.remainingTime: BleCharacteristicDefinition(
        serviceUuid: autoShutdownServiceUuid,
        characteristicUuid: '0000F241-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read, BleGattAccess.notify},
      ),
      BleCharacteristicRole.resetStandbyTimer: BleCharacteristicDefinition(
        serviceUuid: autoShutdownServiceUuid,
        characteristicUuid: '0000F242-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.write},
      ),
      BleCharacteristicRole.controlSource: BleCharacteristicDefinition(
        serviceUuid: controlSourceServiceUuid,
        characteristicUuid: '0000F260-0000-1000-8000-00805F9B34FB',
        access: const {
          BleGattAccess.read,
          BleGattAccess.write,
          BleGattAccess.notify,
        },
      ),
    },
    matchRule: BleDeviceMatchRule(
      deviceNames: targetDeviceNames,
      requiredServiceUuids: const <String>[
        deviceInformationServiceUuid,
        signalServiceUuid,
      ],
      optionalServiceUuids: const <String>[
        batteryServiceUuid,
        gapServiceUuid,
        validationServiceUuid,
        statusServiceUuid,
        autoShutdownServiceUuid,
        controlSourceServiceUuid,
      ],
      readExpectations: <BleCharacteristicReadExpectation>[
        BleCharacteristicReadExpectation(
          role: BleCharacteristicRole.modelIdentity,
          expectedValue: modelIdentityValue,
        ),
      ],
    ),
  );
}
