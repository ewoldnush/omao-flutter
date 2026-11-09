import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_platform_device_identity.dart';

void main() {
  group('core.bluetooth.platform-device-identity', () {
    test('normalizes-mac-addresses-and-preserves-system-ble-identifiers', () {
      final androidMac = BlePlatformDeviceIdentity.fromPlatformId(
        'AA:bb:CC:dd:EE:ff',
      );
      final iosAdvertisedMac = BlePlatformDeviceIdentity.fromPlatformId(
        '12:34:56:78:9A:BC',
      );
      final iosSystemIdentifier = BlePlatformDeviceIdentity.fromPlatformId(
        'e006b3a7-ef7b-4980-a668-1f8005f84383',
      );

      expect(androidMac.value, 'AA:BB:CC:DD:EE:FF');
      expect(androidMac.source, BlePlatformDeviceIdentitySource.macAddress);
      expect(
        iosAdvertisedMac.source,
        BlePlatformDeviceIdentitySource.macAddress,
      );
      expect(
        iosSystemIdentifier.source,
        BlePlatformDeviceIdentitySource.systemBleIdentifier,
      );
    });

    test('rejects-empty-platform-identifier', () {
      expect(
        () => BlePlatformDeviceIdentity.fromPlatformId('  '),
        throwsArgumentError,
      );
    });
  });
}
