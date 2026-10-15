import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../ble_device_protocol.dart';
import '../models/ble_signal.dart';
import '../models/device_signal.dart';

/// Profile for the supported dual-motor OMAO-ONE protocol.
///
/// It is intentionally not wired into the active connection/send flow yet.
/// Keeping the legacy protocol behind this adapter makes future profile
/// selection possible without changing its established on-wire encoding.
class LegacyDualMotorBleDeviceProfile implements BleDeviceProfile {
  LegacyDualMotorBleDeviceProfile({
    BleDeviceProtocol? protocol,
    BleDeviceProfileConfig? configuration,
  }) : _protocol = protocol ?? BleDeviceProtocol(),
       configuration = configuration ?? legacyConfiguration;

  static const profileId = 'omao.dual-motor.legacy-v1';
  static final legacyConfiguration = BleDeviceProfileConfig(
    id: profileId,
    modelName: 'OMAO Legacy Dual Motor',
    characteristics: {
      BleCharacteristicRole.modelIdentity: BleCharacteristicDefinition(
        serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
        characteristicUuid: '00002A24-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.serialNumber: BleCharacteristicDefinition(
        serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
        characteristicUuid: BleDeviceProtocol.serialNumberCharacteristicUuid,
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.firmwareRevision: BleCharacteristicDefinition(
        serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
        characteristicUuid: '00002A26-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.hardwareRevision: BleCharacteristicDefinition(
        serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
        characteristicUuid: '00002A27-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.manufacturerName: BleCharacteristicDefinition(
        serviceUuid: '0000180A-0000-1000-8000-00805F9B34FB',
        characteristicUuid: '00002A29-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.batteryLevel: BleCharacteristicDefinition(
        serviceUuid: '0000180F-0000-1000-8000-00805F9B34FB',
        characteristicUuid: BleDeviceProtocol.batteryCharacteristicUuid,
        access: const {BleGattAccess.read, BleGattAccess.notify},
      ),
      BleCharacteristicRole.deviceName: BleCharacteristicDefinition(
        serviceUuid: '00001800-0000-1000-8000-00805F9B34FB',
        characteristicUuid: BleDeviceProtocol.deviceNameCharacteristicUuid,
        access: const {BleGattAccess.read, BleGattAccess.write},
      ),
      BleCharacteristicRole.factoryDate: BleCharacteristicDefinition(
        serviceUuid: '0000F000-0000-1000-8000-00805F9B34FB',
        characteristicUuid: '0000F201-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.factoryCode: BleCharacteristicDefinition(
        serviceUuid: '0000F000-0000-1000-8000-00805F9B34FB',
        characteristicUuid: '0000F202-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.currentGear: BleCharacteristicDefinition(
        serviceUuid: '0000F001-0000-1000-8000-00805F9B34FB',
        characteristicUuid: BleDeviceProtocol.notifyCharacteristicUuid,
        access: const {BleGattAccess.read},
      ),
      BleCharacteristicRole.vibrationType: BleCharacteristicDefinition(
        serviceUuid: '0000F001-0000-1000-8000-00805F9B34FB',
        characteristicUuid: BleDeviceProtocol.vibrationTypeCharacteristicUuid,
        access: const {BleGattAccess.read, BleGattAccess.notify},
      ),
      BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
        serviceUuid: BleDeviceProtocol.serviceUuid,
        characteristicUuid: BleDeviceProtocol.writeCharacteristicUuid,
        access: const {
          BleGattAccess.read,
          BleGattAccess.write,
          BleGattAccess.notify,
        },
        required: true,
      ),
      BleCharacteristicRole.standbyTimeout: BleCharacteristicDefinition(
        serviceUuid: '0000F005-0000-1000-8000-00805F9B34FB',
        characteristicUuid: '0000F240-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.read, BleGattAccess.write},
      ),
      BleCharacteristicRole.remainingTime: BleCharacteristicDefinition(
        serviceUuid: '0000F005-0000-1000-8000-00805F9B34FB',
        characteristicUuid: BleDeviceProtocol.remainingTimeCharacteristicUuid,
        access: const {BleGattAccess.read, BleGattAccess.notify},
      ),
      BleCharacteristicRole.resetStandbyTimer: BleCharacteristicDefinition(
        serviceUuid: '0000F005-0000-1000-8000-00805F9B34FB',
        characteristicUuid: '0000F242-0000-1000-8000-00805F9B34FB',
        access: const {BleGattAccess.write},
      ),
      BleCharacteristicRole.controlSource: BleCharacteristicDefinition(
        serviceUuid: '0000F006-0000-1000-8000-00805F9B34FB',
        characteristicUuid: BleDeviceProtocol.controlSourceCharacteristicUuid,
        access: const {
          BleGattAccess.read,
          BleGattAccess.write,
          BleGattAccess.notify,
        },
      ),
    },
    matchRule: BleDeviceMatchRule(
      namePrefixes: BleDeviceProtocol.targetNamePrefixes,
      manufacturerId: BleDeviceProtocol.targetManufacturerId,
      requiredServiceUuids: [BleDeviceProtocol.serviceUuid],
    ),
  );

  final BleDeviceProtocol _protocol;

  @override
  final BleDeviceProfileConfig configuration;

  @override
  String get id => configuration.id;

  @override
  BleSignalEndpoints get signalEndpoints => configuration.signalEndpoints;

  @override
  Uint8List encode(DeviceSignal signal) => _protocol.encodeSignal(
    BleSignal(
      swing: signal.levelOf(DeviceSignalOutput.swing),
      vibration: signal.levelOf(DeviceSignalOutput.vibration),
      source: SignalSource.preset,
      durationMs: signal.durationMs,
      delayMs: signal.delayMs,
    ),
  );
}
