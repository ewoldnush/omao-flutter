import 'dart:typed_data';

abstract interface class BleSignalTransport {
  bool get isConnected;

  bool get hasActiveLink;

  Future<bool> writePayload(Uint8List payload, {bool isSafetyStop = false});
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
