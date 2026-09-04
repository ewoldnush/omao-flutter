import 'dart:typed_data';

abstract interface class BleSignalTransport {
  bool get isConnected;

  bool get hasActiveLink;

  Future<bool> writePayload(Uint8List payload, {bool isSafetyStop = false});
}
