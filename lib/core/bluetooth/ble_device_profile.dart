import 'dart:typed_data';

import 'models/ble_signal.dart';

/// Describes the GATT endpoint and frame encoder for one BLE device protocol.
///
/// This is deliberately a core-BLE abstraction. It does not expose controller
/// pages, waveform configuration, or product-level device capabilities.
abstract interface class BleDeviceProfile {
  /// Stable identifier persisted only when a caller needs to remember which
  /// protocol was selected for a device.
  String get id;

  /// GATT endpoints required to write signal packets for this protocol.
  BleSignalEndpoints get signalEndpoints;

  /// Encodes the existing logical signal into this profile's wire format.
  Uint8List encodeSignal(BleSignal signal);
}

/// The GATT endpoints used by a [BleDeviceProfile] for signal output.
class BleSignalEndpoints {
  const BleSignalEndpoints({
    required this.serviceUuid,
    required this.writeCharacteristicUuid,
    this.notifyCharacteristicUuid,
  });

  final String serviceUuid;
  final String writeCharacteristicUuid;
  final String? notifyCharacteristicUuid;
}
