import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile_resolver.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';

void main() {
  group('core.bluetooth.device-profile.resolver', () {
    test('matches-and-validates-model', () {
      final profile = _FakeProfile(
        BleDeviceProfileConfig(
          id: 'omao.dual-motor.variant-a',
          modelName: 'OMAO Variant A',
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: 'signal-service',
            writeCharacteristicUuid: 'signal-write',
          ),
          matchRule: BleDeviceMatchRule(
            namePrefixes: ['OMAO-A'],
            manufacturerId: 511,
            manufacturerDataPrefix: [0x10, 0x20],
            requiredServiceUuids: ['required-service'],
            readExpectations: [
              BleCharacteristicReadExpectation(
                characteristicUuid: 'model-characteristic',
                expectedValue: [0xAB, 0xCD],
              ),
            ],
          ),
        ),
      );
      final resolver = BleDeviceProfileResolver([profile]);
      BleDeviceProfileResolutionInput input({
        String name = 'OMAO-A Device',
        Map<int, List<int>> manufacturerData = const {
          511: [0x10, 0x20, 0x30],
        },
        Iterable<String> serviceUuids = const ['required-service'],
        Map<String, List<int>> characteristicValues = const {
          'model-characteristic': [0xAB, 0xCD],
        },
      }) => BleDeviceProfileResolutionInput(
        name: name,
        manufacturerData: manufacturerData,
        serviceUuids: serviceUuids,
        characteristicValues: characteristicValues,
      );

      expect(
        resolver.resolve(
          input(
            name: ' OMAO-A Device ',
            serviceUuids: ['REQUIRED-SERVICE'],
            characteristicValues: {
              'MODEL-CHARACTERISTIC': [0xAB, 0xCD],
            },
          ),
        ),
        same(profile),
      );

      expect(resolver.resolve(input(name: 'Other Device')), isNull);
      expect(
        resolver.resolve(
          input(
            manufacturerData: {
              512: [0x10, 0x20],
            },
          ),
        ),
        isNull,
      );
      expect(
        resolver.resolve(
          input(
            manufacturerData: {
              511: [0x10, 0x21],
            },
          ),
        ),
        isNull,
      );
      expect(resolver.resolve(input(serviceUuids: const [])), isNull);
      expect(
        resolver.resolve(
          input(
            characteristicValues: {
              'model-characteristic': [0xAB],
            },
          ),
        ),
        isNull,
      );
    });

    test('advertisement-candidates-defer-characteristic-validation', () {
      final profile = _FakeProfile(
        BleDeviceProfileConfig(
          id: 'omao.variant.with-model-read',
          modelName: 'OMAO Variant',
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: 'signal-service',
            writeCharacteristicUuid: 'signal-write',
          ),
          matchRule: BleDeviceMatchRule(
            namePrefixes: <String>['OMAO'],
            requiredServiceUuids: <String>['signal-service'],
            readExpectations: <BleCharacteristicReadExpectation>[
              BleCharacteristicReadExpectation(
                characteristicUuid: 'model-characteristic',
                expectedValue: const <int>[0xA5],
              ),
            ],
          ),
        ),
      );
      final resolver = BleDeviceProfileResolver(<BleDeviceProfile>[profile]);
      final advertisement = BleDeviceProfileResolutionInput(
        name: 'OMAO device',
        serviceUuids: const <String>['signal-service'],
      );

      expect(
        resolver.candidatesForAdvertisement(advertisement),
        <BleDeviceProfile>[profile],
      );
      expect(resolver.resolve(advertisement), isNull);
    });

    test('selects-first-fully-matching-profile-in-configuration-order', () {
      _FakeProfile profile(String id) => _FakeProfile(
        BleDeviceProfileConfig(
          id: id,
          modelName: id,
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: 'signal-service',
            writeCharacteristicUuid: 'signal-write',
          ),
          matchRule: BleDeviceMatchRule(namePrefixes: <String>['OMAO']),
        ),
      );

      final first = profile('first');
      final second = profile('second');
      final resolver = BleDeviceProfileResolver(<BleDeviceProfile>[
        first,
        second,
      ]);

      expect(
        resolver.resolve(BleDeviceProfileResolutionInput(name: 'OMAO device')),
        same(first),
      );
    });
  });
}

class _FakeProfile implements BleDeviceProfile {
  const _FakeProfile(this.configuration);

  @override
  final BleDeviceProfileConfig configuration;

  @override
  String get id => configuration.id;

  @override
  BleSignalEndpoints get signalEndpoints => configuration.signalEndpoints;

  @override
  Uint8List encode(DeviceSignal signal) => Uint8List(0);
}
