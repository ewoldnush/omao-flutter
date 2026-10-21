import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../ble_signal_frame_encoder.dart';
import '../models/device_signal.dart';
import 'omao_one_ble_profile_configuration.dart';

/// Adapter that preserves OMAO-ONE's established five-byte control frame.
class LegacyDualMotorSignalFrameEncoder implements BleSignalFrameEncoder {
  @override
  Uint8List encode(DeviceSignal signal) {
    final swing = _clampLevel(signal.levelOf(DeviceSignalOutput.swing));
    final vibration = _clampLevel(signal.levelOf(DeviceSignalOutput.vibration));
    final duration = (signal.durationMs ?? 200).clamp(0, 0xFFFF);
    final delay = (signal.delayMs ?? 0).clamp(0, 0x64);
    return Uint8List.fromList(<int>[
      swing,
      vibration,
      (duration >> 8) & 0xFF,
      duration & 0xFF,
      delay,
    ]);
  }

  int _clampLevel(int value) => value.clamp(0, 100);
}

/// Profile for the supported dual-motor OMAO-ONE protocol.
///
/// It combines the OMAO-ONE GATT configuration with the legacy control-frame
/// encoder, keeping established on-wire bytes unchanged.
class LegacyDualMotorBleDeviceProfile extends ConfiguredBleDeviceProfile {
  LegacyDualMotorBleDeviceProfile({BleDeviceProfileConfig? configuration})
    : super(
        configuration: configuration ?? legacyConfiguration,
        signalFrameEncoder: LegacyDualMotorSignalFrameEncoder(),
      );

  static const profileId = OmaoOneBleProfileConfiguration.profileId;
  static final legacyConfiguration = OmaoOneBleProfileConfiguration.profile;
}
