import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../ble_signal_frame_encoder.dart';
import '../models/device_signal.dart';
import 'omao_mio_ble_profile_configuration.dart';

/// Encodes MIO's observed five-byte `F320` control frame.
///
/// The first byte is reserved by the single-motor firmware.  The real-device
/// probe in commit `e6daa6c53bb48a5e3bc739c596b7` writes vibration strength to
/// byte 1, followed by a big-endian duration and one-byte delay:
/// `[0, vibration, durationHi, durationLo, delay]`.
class OmaoMioSingleMotorSignalFrameEncoder implements BleSignalFrameEncoder {
  const OmaoMioSingleMotorSignalFrameEncoder();

  @override
  Uint8List encode(DeviceSignal signal) {
    final vibration = signal.levelOf(DeviceSignalOutput.vibration);
    final duration = (signal.durationMs ?? 200).clamp(0, 0xEA60);
    final delay = (signal.delayMs ?? 0).clamp(0, 0x64);
    return Uint8List.fromList(<int>[
      0,
      vibration,
      (duration >> 8) & 0xFF,
      duration & 0xFF,
      delay,
    ]);
  }
}

/// Runtime BLE Profile for the single-motor OMAO MIO peripheral.
///
/// It shares the common output boundary with OMAO-ONE, while retaining MIO's
/// distinct identity metadata and its reserved leading control byte.
class OmaoMioSingleMotorBleDeviceProfile extends ConfiguredBleDeviceProfile {
  OmaoMioSingleMotorBleDeviceProfile({BleDeviceProfileConfig? configuration})
    : super(
        configuration: configuration ?? OmaoMioBleProfileConfiguration.profile,
        signalFrameEncoder: const OmaoMioSingleMotorSignalFrameEncoder(),
      );

  static const profileId = OmaoMioBleProfileConfiguration.profileId;
}
