/// The platform-originated identifier used to address one BLE peripheral.
///
/// FlutterBluePlus exposes Android's remote ID as a 48-bit MAC address and
/// iOS's remote ID as the CoreBluetooth system UUID. If an iOS adapter exposes
/// a broadcast MAC instead, it is also represented as [macAddress].
enum BlePlatformDeviceIdentitySource { macAddress, systemBleIdentifier }

/// Normalizes the identity fact supplied by the active BLE platform adapter.
///
/// This is deliberately not a hardware record or a cross-platform identity:
/// it is the identifier that must be passed back to the same adapter when a
/// selected scan candidate is connected.
class BlePlatformDeviceIdentity {
  factory BlePlatformDeviceIdentity.fromPlatformId(String platformId) {
    final trimmed = platformId.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(platformId, 'platformId', 'must not be empty');
    }
    final isMacAddress = _macAddressPattern.hasMatch(trimmed);
    return BlePlatformDeviceIdentity._(
      // Android adapters may report the same MAC address with different
      // letter casing across advertisements. Keep one stable discovery key.
      value: isMacAddress ? trimmed.toUpperCase() : trimmed,
      source:
          isMacAddress
              ? BlePlatformDeviceIdentitySource.macAddress
              : BlePlatformDeviceIdentitySource.systemBleIdentifier,
    );
  }

  const BlePlatformDeviceIdentity._({
    required this.value,
    required this.source,
  });

  static final RegExp _macAddressPattern = RegExp(
    r'^[0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5}$',
  );

  final String value;
  final BlePlatformDeviceIdentitySource source;
}
