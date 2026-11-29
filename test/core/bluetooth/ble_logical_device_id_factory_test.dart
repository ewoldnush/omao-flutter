import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_logical_device_id_factory.dart';

void main() {
  group('device.logical-id.factory', () {
    const factory = BleLogicalDeviceIdFactory();

    test('canonicalizes-versioned-identity', () {
      expect(
        factory.forPlatformDeviceId('aa:bb:cc:dd:ee:ff'),
        'ldid:v1:platform:${_base64Url('AA:BB:CC:DD:EE:FF')}',
      );
      expect(
        factory.forPlatformDeviceId('ios-system-id'),
        'ldid:v1:platform:${_base64Url('ios-system-id')}',
      );
      expect(
        factory.forSerialNumber(
          profileId: 'omao-mio',
          serialNumber: 'SERIAL-42',
        ),
        'ldid:v1:serial:${_base64Url('omao-mio')}:${_base64Url('SERIAL-42')}',
      );
      expect(() => factory.forPlatformDeviceId(' '), throwsArgumentError);
      expect(
        () => factory.forSerialNumber(profileId: ' ', serialNumber: 'SN'),
        throwsArgumentError,
      );
    });

    test('applies-profile-declared-case-policy-only', () {
      expect(
        factory.forSerialNumber(profileId: 'omao-mio', serialNumber: 'sn-42'),
        isNot(
          factory.forSerialNumber(profileId: 'omao-mio', serialNumber: 'SN-42'),
        ),
      );
      expect(
        factory.forSerialNumber(
          profileId: 'omao-mio',
          serialNumber: 'sn-42',
          casePolicy: BleSerialNumberCasePolicy.asciiCaseInsensitive,
        ),
        factory.forSerialNumber(
          profileId: 'omao-mio',
          serialNumber: 'SN-42',
          casePolicy: BleSerialNumberCasePolicy.asciiCaseInsensitive,
        ),
      );
    });
  });
}

String _base64Url(String value) =>
    base64Url.encode(utf8.encode(value)).replaceAll('=', '');
