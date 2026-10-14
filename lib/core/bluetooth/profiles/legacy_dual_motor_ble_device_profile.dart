import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../ble_device_protocol.dart';
import '../models/ble_signal.dart';

/// Profile for the currently supported dual-motor OMAO protocol.
///
/// It is intentionally not wired into the active connection/send flow yet.
/// Keeping the legacy protocol behind this adapter makes future profile
/// selection possible without changing its established on-wire encoding.
class LegacyDualMotorBleDeviceProfile implements BleDeviceProfile {
  LegacyDualMotorBleDeviceProfile({BleDeviceProtocol? protocol})
    : _protocol = protocol ?? BleDeviceProtocol();

  static const profileId = 'omao.dual-motor.legacy-v1';

  final BleDeviceProtocol _protocol;

  @override
  String get id => profileId;

  @override
  BleSignalEndpoints get signalEndpoints => const BleSignalEndpoints(
    serviceUuid: BleDeviceProtocol.serviceUuid,
    writeCharacteristicUuid: BleDeviceProtocol.writeCharacteristicUuid,
    notifyCharacteristicUuid: BleDeviceProtocol.notifyCharacteristicUuid,
  );

  @override
  Uint8List encodeSignal(BleSignal signal) => _protocol.encodeSignal(signal);
}
