import 'dart:typed_data';

import 'ble_device_output_encoder.dart';

abstract interface class BleSignalTransport {
  bool get isConnected;

  bool get hasActiveLink;

  Future<bool> writePayload(Uint8List payload, {bool isSafetyStop = false});
}

/// Transport capable of routing a profile-encoded output to its declared GATT
/// endpoint. The sender deliberately depends on this boundary instead of on
/// connection-manager fields or platform characteristic objects.
abstract interface class BleDeviceOutputTransport
    implements BleSignalTransport {
  /// Writes [output] only when its profile and endpoint belong to the current
  /// ready device session.
  Future<bool> writeOutput(BleDeviceOutput output, {bool isSafetyStop = false});
}

/// Profile-output counterpart to [SessionAwareBleSignalTransport].
///
/// It prevents a queued normal output from an ended account session from
/// reaching either a legacy or profile-confirmed device connection.
abstract interface class SessionAwareBleDeviceOutputTransport
    implements BleDeviceOutputTransport {
  Future<bool> writeOutputForSession(
    BleDeviceOutput output, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  });
}

/// A transport that validates the account session immediately before a
/// physical write, rejecting packets queued by an invalidated session.
abstract interface class SessionAwareBleSignalTransport
    implements BleSignalTransport {
  Future<bool> writePayloadForSession(
    Uint8List payload, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  });
}
