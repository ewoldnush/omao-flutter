import 'dart:convert';

import 'ble_platform_device_identity.dart';
import 'ble_device_profile.dart';

/// Creates the versioned Registry key for a profile-confirmed physical device.
///
/// The identifier is deliberately opaque outside Core BLE.  Its version and
/// proof kind make persisted bindings forward-migratable without guessing how
/// a pre-versioned string was originally produced.
class BleLogicalDeviceIdFactory {
  const BleLogicalDeviceIdFactory();

  static const version = 'v1';

  String forPlatformDeviceId(String platformDeviceId) {
    final identity = BlePlatformDeviceIdentity.fromPlatformId(platformDeviceId);
    final proof = switch (identity.source) {
      BlePlatformDeviceIdentitySource.macAddress =>
        identity.value.toUpperCase(),
      BlePlatformDeviceIdentitySource.systemBleIdentifier => identity.value,
    };
    return 'ldid:$version:platform:${_encode(proof)}';
  }

  String forSerialNumber({
    required String profileId,
    required String serialNumber,
    BleSerialNumberCasePolicy casePolicy =
        BleSerialNumberCasePolicy.caseSensitive,
  }) {
    final namespace = profileId.trim();
    final serial = _applyCasePolicy(serialNumber.trim(), casePolicy);
    if (namespace.isEmpty || serial.isEmpty) {
      throw ArgumentError(
        'Profile namespace and serial number must not be empty',
      );
    }
    return 'ldid:$version:serial:${_encode(namespace)}:${_encode(serial)}';
  }

  static String _encode(String value) =>
      base64Url.encode(utf8.encode(value)).replaceAll('=', '');

  static String _applyCasePolicy(
    String value,
    BleSerialNumberCasePolicy casePolicy,
  ) => switch (casePolicy) {
    BleSerialNumberCasePolicy.caseSensitive => value,
    BleSerialNumberCasePolicy.asciiCaseInsensitive => value.replaceAllMapped(
      RegExp('[a-z]'),
      (match) => match.group(0)!.toUpperCase(),
    ),
  };
}
