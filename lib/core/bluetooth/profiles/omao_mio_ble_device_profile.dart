import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../ble_signal_frame_encoder.dart';
import '../models/device_signal.dart';
import 'omao_mio_ble_profile_configuration.dart';

class OmaoMioSignalFrameEncoder implements BleSignalFrameEncoder {
  const OmaoMioSignalFrameEncoder();

  @override
  Uint8List encode(DeviceSignal signal) {
    if (signal.levels.keys.any((key) => key != DeviceSignalOutput.vibration)) {
      throw ArgumentError('OMAO-MIO only supports the vibration output');
    }
    final duration = (signal.durationMs ?? 200).clamp(0, 0xFFFF);
    final delay = (signal.delayMs ?? 0).clamp(0, 100);
    return Uint8List.fromList([
      signal.levelOf(DeviceSignalOutput.vibration),
      0,
      (duration >> 8) & 0xFF,
      duration & 0xFF,
      delay,
    ]);
  }
}

class OmaoMioBleDeviceProfile extends ConfiguredBleDeviceProfile {
  OmaoMioBleDeviceProfile()
    : super(
        configuration: OmaoMioBleProfileConfiguration.profile,
        signalFrameEncoder: const OmaoMioSignalFrameEncoder(),
      );
}
