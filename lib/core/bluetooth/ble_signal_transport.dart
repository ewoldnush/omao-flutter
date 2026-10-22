import 'ble_device_output_encoder.dart';

/// Transport boundary for profile-encoded device output.
///
/// Raw payload writes are deliberately not part of this contract. Every
/// production write must carry the Profile id and the GATT endpoint that were
/// confirmed by the active [BleDeviceSession].
abstract interface class BleDeviceOutputTransport {
  bool get isConnected;

  bool get hasActiveLink;

  /// Writes [output] only when its profile and endpoint belong to the current
  /// ready device session.
  Future<bool> writeOutput(BleDeviceOutput output, {bool isSafetyStop = false});
}

/// Prevents a queued normal output from an ended account session from reaching
/// a profile-confirmed device connection.
abstract interface class SessionAwareBleDeviceOutputTransport
    implements BleDeviceOutputTransport {
  Future<bool> writeOutputForSession(
    BleDeviceOutput output, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  });
}
