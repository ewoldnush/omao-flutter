import 'dart:typed_data';

import 'models/device_signal.dart';

/// Encodes a device-independent motor [DeviceSignal] into one protocol frame.
///
/// Implementations own only the device-specific byte layout. They do not know
/// GATT UUIDs, connect to a device, or perform writes.
abstract interface class BleSignalFrameEncoder {
  Uint8List encode(DeviceSignal signal);
}
