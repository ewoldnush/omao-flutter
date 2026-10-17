import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../ble_device_protocol.dart';
import '../ble_signal_frame_encoder.dart';
import '../models/ble_signal.dart';
import '../models/device_signal.dart';
import 'omao_one_ble_profile_configuration.dart';

/// Adapter that preserves OMAO-ONE's established five-byte control frame.
class LegacyDualMotorSignalFrameEncoder implements BleSignalFrameEncoder {
  LegacyDualMotorSignalFrameEncoder({BleDeviceProtocol? protocol})
    : _protocol = protocol ?? BleDeviceProtocol();

  final BleDeviceProtocol _protocol;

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

/// Profile for the supported dual-motor OMAO-ONE protocol.
///
/// It combines the OMAO-ONE GATT configuration with the legacy control-frame
/// encoder, keeping established on-wire bytes unchanged.
class LegacyDualMotorBleDeviceProfile extends ConfiguredBleDeviceProfile {
  LegacyDualMotorBleDeviceProfile({
    BleDeviceProtocol? protocol,
    BleDeviceProfileConfig? configuration,
  }) : super(
         configuration: configuration ?? legacyConfiguration,
         signalFrameEncoder: LegacyDualMotorSignalFrameEncoder(
           protocol: protocol,
         ),
       );

  static const profileId = OmaoOneBleProfileConfiguration.profileId;
  static final legacyConfiguration = OmaoOneBleProfileConfiguration.profile;
}
