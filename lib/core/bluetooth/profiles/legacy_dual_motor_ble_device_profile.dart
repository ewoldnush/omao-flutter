import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../ble_device_protocol.dart';
import '../models/ble_signal.dart';
import '../models/device_signal.dart';
import 'omao_one_ble_profile_configuration.dart';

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

  static const profileId = OmaoOneBleProfileConfiguration.profileId;
  static final legacyConfiguration = OmaoOneBleProfileConfiguration.profile;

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
