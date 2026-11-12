import 'dart:convert';

import 'ble_device_profile.dart';

sealed class BleTelemetryDecodeResult {
  const BleTelemetryDecodeResult();
}

class BleTelemetryValue extends BleTelemetryDecodeResult {
  const BleTelemetryValue({required this.role, required this.value});

  final BleCharacteristicRole role;
  final Object value;
}

class BleTelemetryDecodeFailure extends BleTelemetryDecodeResult {
  const BleTelemetryDecodeFailure({
    required this.role,
    required this.reason,
    required this.bytes,
  });

  final BleCharacteristicRole role;
  final BleTelemetryDecodeFailureReason reason;
  final List<int> bytes;
}

enum BleTelemetryTransportFailureReason { readFailed, subscribeFailed }

/// A Profile-declared telemetry endpoint could not be read or subscribed.
///
/// This remains non-fatal for the BLE session, but lets a feature distinguish
/// a pending value from a failed status read.
class BleTelemetryTransportFailure extends BleTelemetryDecodeResult {
  const BleTelemetryTransportFailure({
    required this.role,
    required this.reason,
  });

  final BleCharacteristicRole role;
  final BleTelemetryTransportFailureReason reason;
}

enum BleTelemetryDecodeFailureReason {
  invalidLength,
  invalidValue,
  invalidEncoding,
}

/// Pure, profile-role based telemetry decoder. It never reads GATT or owns a
/// subscription; unregistered roles deliberately return null.
class BleDeviceReadDecoder {
  const BleDeviceReadDecoder();

  static const supportedRoles = <BleCharacteristicRole>{
    BleCharacteristicRole.serialNumber,
    BleCharacteristicRole.batteryLevel,
    BleCharacteristicRole.deviceName,
    BleCharacteristicRole.currentGear,
    BleCharacteristicRole.vibrationType,
    BleCharacteristicRole.remainingTime,
  };

  BleTelemetryDecodeResult? decode(BleCharacteristicRole role, List<int> raw) {
    if (!supportedRoles.contains(role)) return null;
    final bytes = List<int>.unmodifiable(raw);
    if (role == BleCharacteristicRole.serialNumber ||
        role == BleCharacteristicRole.deviceName) {
      if (bytes.isEmpty) {
        return BleTelemetryDecodeFailure(
          role: role,
          reason: BleTelemetryDecodeFailureReason.invalidLength,
          bytes: bytes,
        );
      }
      try {
        final value = utf8.decode(bytes, allowMalformed: false).trim();
        if (value.isEmpty) {
          return BleTelemetryDecodeFailure(
            role: role,
            reason: BleTelemetryDecodeFailureReason.invalidValue,
            bytes: bytes,
          );
        }
        return BleTelemetryValue(role: role, value: value);
      } on FormatException {
        return BleTelemetryDecodeFailure(
          role: role,
          reason: BleTelemetryDecodeFailureReason.invalidEncoding,
          bytes: bytes,
        );
      }
    }
    if (role == BleCharacteristicRole.currentGear) {
      if (bytes.isEmpty) {
        return BleTelemetryDecodeFailure(
          role: role,
          reason: BleTelemetryDecodeFailureReason.invalidLength,
          bytes: bytes,
        );
      }
      return BleTelemetryValue(role: role, value: bytes);
    }
    if (bytes.length != 1) {
      return BleTelemetryDecodeFailure(
        role: role,
        reason: BleTelemetryDecodeFailureReason.invalidLength,
        bytes: bytes,
      );
    }
    final value = bytes.single;
    if (role == BleCharacteristicRole.batteryLevel && value > 100) {
      return BleTelemetryDecodeFailure(
        role: role,
        reason: BleTelemetryDecodeFailureReason.invalidValue,
        bytes: bytes,
      );
    }
    if (role == BleCharacteristicRole.remainingTime && value > 60) {
      return BleTelemetryDecodeFailure(
        role: role,
        reason: BleTelemetryDecodeFailureReason.invalidValue,
        bytes: bytes,
      );
    }
    return BleTelemetryValue(role: role, value: value);
  }
}
