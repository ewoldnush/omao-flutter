import 'dart:typed_data';

import 'ble_device_profile.dart';
import 'models/device_signal.dart';

/// Transport-ready output produced by a [BleDeviceProfile].
class BleDeviceOutput {
  const BleDeviceOutput({
    required this.profileId,
    required this.signalEndpoints,
    required this.payload,
  });

  final String profileId;
  final BleSignalEndpoints signalEndpoints;
  final Uint8List payload;
}

/// Converts a logical [DeviceSignal] into a profile-specific BLE output.
///
/// The component has no connection or write side effects. A future sender can
/// consume [BleDeviceOutput] without knowing a device protocol's UUIDs or
/// byte layout.
class BleDeviceOutputEncoder {
  const BleDeviceOutputEncoder(this._profile);

  final BleDeviceProfile _profile;

  BleDeviceOutput encode(DeviceSignal signal) => BleDeviceOutput(
    profileId: _profile.id,
    signalEndpoints: _profile.signalEndpoints,
    payload: _profile.signalFrameEncoder.encode(signal),
  );
}
