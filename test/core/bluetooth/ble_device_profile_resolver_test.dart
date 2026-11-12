import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile_resolver.dart';
import 'package:omao_app/core/bluetooth/ble_gatt_characteristic_key.dart';
import 'package:omao_app/core/bluetooth/ble_gatt_facts.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_single_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_frame_encoder.dart';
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
                serviceUuid: 'required-service',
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
        Map<BleGattCharacteristicKey, List<int>>? characteristicValues,
      }) => BleDeviceProfileResolutionInput(
        name: name,
        manufacturerData: manufacturerData,
        serviceUuids: serviceUuids,
        characteristicValues:
            characteristicValues ??
            {
              const BleGattCharacteristicKey(
                serviceUuid: 'required-service',
                characteristicUuid: 'model-characteristic',
              ): [0xAB, 0xCD],
            },
      );

      expect(
        resolver.resolve(
          input(
            name: ' OMAO-A Device ',
            serviceUuids: ['REQUIRED-SERVICE'],
            characteristicValues: {
              const BleGattCharacteristicKey(
                serviceUuid: 'REQUIRED-SERVICE',
                characteristicUuid: 'MODEL-CHARACTERISTIC',
              ): [0xAB, 0xCD],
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
              const BleGattCharacteristicKey(
                serviceUuid: 'required-service',
                characteristicUuid: 'model-characteristic',
              ): [0xAB],
            },
          ),
        ),
        isNull,
      );

      expect(
        () => BleDeviceMatchRule(
          requiredServiceUuids: const <String>['signal-service'],
          optionalServiceUuids: const <String>['SIGNAL-SERVICE'],
        ),
        throwsArgumentError,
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
                serviceUuid: 'signal-service',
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

    test('distinguishes-required-and-optional-services', () {
      final profile = _FakeProfile(
        BleDeviceProfileConfig(
          id: 'omao.variant.optional-services',
          modelName: 'OMAO Variant',
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: 'signal-service',
            writeCharacteristicUuid: 'signal-write',
          ),
          matchRule: BleDeviceMatchRule(
            requiredServiceUuids: const <String>['signal-service'],
            optionalServiceUuids: const <String>[
              'battery-service',
              'timer-service',
            ],
          ),
        ),
      );
      final resolver = BleDeviceProfileResolver(<BleDeviceProfile>[profile]);

      final withoutOptional = resolver.resolveWithServiceAvailability(
        BleDeviceProfileResolutionInput(
          name: 'OMAO device',
          serviceUuids: const <String>['signal-service'],
        ),
      );
      expect(withoutOptional?.profile, same(profile));
      expect(withoutOptional?.availableOptionalServiceUuids, isEmpty);
      expect(withoutOptional?.missingOptionalServiceUuids, {
        'BATTERY-SERVICE',
        'TIMER-SERVICE',
      });

      final withOptional = resolver.resolveWithServiceAvailability(
        BleDeviceProfileResolutionInput(
          name: 'OMAO device',
          serviceUuids: const <String>['signal-service', 'Battery-Service'],
        ),
      );
      expect(withOptional?.profile, same(profile));
      expect(withOptional?.availableOptionalServiceUuids, {'BATTERY-SERVICE'});
      expect(withOptional?.missingOptionalServiceUuids, {'TIMER-SERVICE'});

      expect(
        resolver.resolve(
          BleDeviceProfileResolutionInput(
            name: 'OMAO device',
            serviceUuids: const <String>['battery-service'],
          ),
        ),
        isNull,
      );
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

    test('advertisement-ignores-gatt-requirements', () {
      final profile = _profileForGatt();
      expect(
        BleDeviceProfileResolver([profile]).matchAdvertisement(
          BleDeviceProfileResolutionInput(name: 'OMAO device'),
        ),
        [profile],
      );
    });

    test(
      'advertisement.omao-one-requires-exact-name-but-not-manufacturer-or-advertised-services',
      () {
        final profile = LegacyDualMotorBleDeviceProfile();
        final resolver = BleDeviceProfileResolver(<BleDeviceProfile>[profile]);

        List<BleDeviceProfile> candidates({
          required String name,
          Map<int, List<int>> manufacturerData = const <int, List<int>>{},
          Iterable<String> serviceUuids = const <String>[],
        }) => resolver.matchAdvertisement(
          BleDeviceProfileResolutionInput(
            name: name,
            manufacturerData: manufacturerData,
            serviceUuids: serviceUuids,
          ),
        );

        expect(candidates(name: 'OMAO-ONE'), <BleDeviceProfile>[profile]);
        expect(candidates(name: 'OMAO-ONE-TEST'), isEmpty);
        expect(candidates(name: ''), isEmpty);

        // OMAO-ONE declares no manufacturer constraint, and advertisements do
        // not need to contain the complete GATT service table. Those facts are
        // preserved for later Profile-session confirmation instead.
        expect(
          candidates(
            name: 'OMAO-ONE',
            manufacturerData: const <int, List<int>>{
              999: <int>[0xDE, 0xAD],
            },
          ),
          <BleDeviceProfile>[profile],
        );
        expect(
          candidates(name: 'OMAO-ONE', serviceUuids: const <String>[]),
          <BleDeviceProfile>[profile],
        );
      },
    );

    test('advertisement.omao-mio-requires-exact-name', () {
      final profile = OmaoMioSingleMotorBleDeviceProfile();
      final resolver = BleDeviceProfileResolver(<BleDeviceProfile>[profile]);

      List<BleDeviceProfile> candidates(String name) => resolver
          .matchAdvertisement(BleDeviceProfileResolutionInput(name: name));

      expect(candidates('OMAO-MIO'), <BleDeviceProfile>[profile]);
      expect(candidates('OMAO-MIO-TEST'), isEmpty);
      expect(candidates('SL261CLWWST'), isEmpty);
      expect(candidates(''), isEmpty);
    });

    test('gatt-validation.rejects-missing-required-structure', () {
      final profile = _profileForGatt();
      final resolver = BleDeviceProfileResolver([profile]);
      final missingStructure = resolver.validateGattStructure(
        profile,
        BleGattFacts(),
      );
      expect(missingStructure.isCompatible, isFalse);
      expect(
        missingStructure.failureKinds,
        containsAll(<BleGattValidationFailureKind>[
          BleGattValidationFailureKind.missingRequiredService,
          BleGattValidationFailureKind.missingRequiredCharacteristic,
        ]),
      );

      final missingAccess = resolver.validateGattStructure(
        profile,
        BleGattFacts(
          serviceUuids: ['S'],
          characteristics: [
            BleGattCharacteristicFact(
              serviceUuid: 'S',
              characteristicUuid: 'W',
              access: {BleGattAccess.read},
            ),
          ],
        ),
      );
      expect(
        missingAccess.failureKinds,
        contains(BleGattValidationFailureKind.missingRequiredAccess),
      );
    });

    test('identity-validation.matches-read-expectations', () {
      final profile = _profileForGatt();
      final resolver = BleDeviceProfileResolver([profile]);
      expect(
        resolver.validateIdentity(profile, {
          const BleGattCharacteristicKey(
            serviceUuid: 'S',
            characteristicUuid: 'MODEL',
          ): [1],
        }),
        isTrue,
      );
      expect(
        resolver.validateIdentity(profile, {
          const BleGattCharacteristicKey(
            serviceUuid: 'S',
            characteristicUuid: 'MODEL',
          ): [2],
        }),
        isFalse,
      );
    });

    test('gatt-validation.reports-optional-service-branches', () {
      final profile = _profileForGatt();
      final result = BleDeviceProfileResolver([profile]).validateGattStructure(
        profile,
        BleGattFacts(
          serviceUuids: ['S', 'O'],
          characteristics: [
            BleGattCharacteristicFact(
              serviceUuid: 'S',
              characteristicUuid: 'W',
              access: {BleGattAccess.write},
            ),
          ],
        ),
      );
      expect(result.isCompatible, isTrue);
      expect(result.availableOptionalServiceUuids, {'O'});
    });

    test('identity-validation.distinguishes-service-characteristic-pair', () {
      final profile = _profileForGatt();
      final resolver = BleDeviceProfileResolver([profile]);

      expect(
        resolver.validateIdentity(profile, {
          const BleGattCharacteristicKey(
            serviceUuid: 'other-service',
            characteristicUuid: 'MODEL',
          ): [1],
          const BleGattCharacteristicKey(
            serviceUuid: 'S',
            characteristicUuid: 'MODEL',
          ): [2],
        }),
        isFalse,
      );
      expect(
        resolver.validateIdentity(profile, {
          const BleGattCharacteristicKey(
            serviceUuid: 'other-service',
            characteristicUuid: 'MODEL',
          ): [2],
          const BleGattCharacteristicKey(
            serviceUuid: 'S',
            characteristicUuid: 'MODEL',
          ): [1],
        }),
        isTrue,
      );
    });

    test('confirmation.rejects-ambiguous-profiles', () {
      final first = _profileForGatt();
      final second = _profileForGatt(id: 'other');
      final resolver = BleDeviceProfileResolver([first, second]);
      expect(
        resolver.confirmUnique(
          candidates: [first, second],
          facts: BleGattFacts(
            serviceUuids: ['S', 'O'],
            characteristics: [
              BleGattCharacteristicFact(
                serviceUuid: 'S',
                characteristicUuid: 'W',
                access: {BleGattAccess.write},
              ),
            ],
          ),
          characteristicValues: {
            const BleGattCharacteristicKey(
              serviceUuid: 'S',
              characteristicUuid: 'MODEL',
            ): [1],
          },
        ),
        isNull,
      );
    });
  });
}

_FakeProfile _profileForGatt({String id = 'gatt'}) => _FakeProfile(
  BleDeviceProfileConfig(
    id: id,
    modelName: id,
    characteristics: {
      BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
        serviceUuid: 'S',
        characteristicUuid: 'W',
        access: {BleGattAccess.write},
        required: true,
      ),
    },
    matchRule: BleDeviceMatchRule(
      namePrefixes: ['OMAO'],
      requiredServiceUuids: ['S'],
      optionalServiceUuids: ['O'],
      readExpectations: [
        BleCharacteristicReadExpectation(
          serviceUuid: 'S',
          characteristicUuid: 'MODEL',
          expectedValue: [1],
        ),
      ],
    ),
  ),
);

class _FakeProfile implements BleDeviceProfile {
  const _FakeProfile(this.configuration);

  @override
  final BleDeviceProfileConfig configuration;

  @override
  String get id => configuration.id;

  @override
  BleSignalEndpoints get signalEndpoints => configuration.signalEndpoints;

  @override
  final BleSignalFrameEncoder signalFrameEncoder = const _NoopFrameEncoder();
}

class _NoopFrameEncoder implements BleSignalFrameEncoder {
  const _NoopFrameEncoder();

  @override
  Uint8List encode(DeviceSignal signal) => Uint8List(0);
}
