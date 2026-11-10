import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile_catalog.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile_resolver.dart';
import 'package:omao_app/core/bluetooth/ble_gatt_characteristic_key.dart';
import 'package:omao_app/core/bluetooth/ble_gatt_facts.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';

void main() {
  test('core.bluetooth.mio-discovery.advertisement.filters-candidates', () {
    final resolver = BleDeviceProfileResolver(
      createSupportedBleDeviceProfiles(),
    );
    List<String> ids(
      String name, {
      Map<int, List<int>> manufacturerData = const {},
    }) =>
        resolver
            .matchAdvertisement(
              BleDeviceProfileResolutionInput(
                name: name,
                manufacturerData: manufacturerData,
              ),
            )
            .map((profile) => profile.id)
            .toList();

    expect(ids('OMAO-MIO'), [OmaoMioBleProfileConfiguration.profileId]);
    expect(ids(''), isEmpty);
    expect(
      ids(
        'OMAO-MIO',
        manufacturerData: {
          123: [1],
        },
      ),
      [OmaoMioBleProfileConfiguration.profileId],
    );
    expect(ids('OMAO-MIO-TEST'), isEmpty);
    expect(ids('OMAO-ONE'), ['omao.dual-motor.legacy-v1']);
  });

  test(
    'core.bluetooth.mio-discovery.identity.requires-model-and-structure',
    () {
      final profile = OmaoMioBleDeviceProfile();
      final resolver = BleDeviceProfileResolver([profile]);
      final facts = BleGattFacts(
        serviceUuids: const [
          OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
          OmaoMioBleProfileConfiguration.signalServiceUuid,
        ],
        characteristics: [
          BleGattCharacteristicFact(
            serviceUuid:
                OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
            characteristicUuid: '00002A24-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleGattCharacteristicFact(
            serviceUuid:
                OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
            characteristicUuid: '00002A25-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.read},
          ),
          BleGattCharacteristicFact(
            serviceUuid: OmaoMioBleProfileConfiguration.signalServiceUuid,
            characteristicUuid: '0000F320-0000-1000-8000-00805F9B34FB',
            access: {BleGattAccess.write},
          ),
        ],
      );
      const modelKey = BleGattCharacteristicKey(
        serviceUuid:
            OmaoMioBleProfileConfiguration.deviceInformationServiceUuid,
        characteristicUuid: '00002A24-0000-1000-8000-00805F9B34FB',
      );
      BleDeviceProfile? confirm(BleGattFacts table, List<int> model) =>
          resolver.confirmUnique(
            candidates: [profile],
            facts: table,
            characteristicValues: {modelKey: model},
          );

      expect(
        confirm(facts, OmaoMioBleProfileConfiguration.modelIdentityValue),
        same(profile),
      );
      expect(confirm(facts, 'DVS251NRWWST'.codeUnits), isNull);
      expect(
        confirm(
          BleGattFacts(),
          OmaoMioBleProfileConfiguration.modelIdentityValue,
        ),
        isNull,
      );
      expect(
        resolver
            .validateGattStructure(profile, facts)
            .missingOptionalServiceUuids,
        contains(OmaoMioBleProfileConfiguration.batteryServiceUuid),
      );
    },
  );

  test('core.bluetooth.mio-output.vibration.encodes-fixed-frame', () {
    const encoder = OmaoMioSignalFrameEncoder();
    expect(encoder.encode(DeviceSignal(levels: const {})), [0, 0, 0, 200, 0]);
    expect(
      encoder.encode(
        DeviceSignal(
          levels: const {DeviceSignalOutput.vibration: 70},
          durationMs: 0x1234,
          delayMs: 100,
        ),
      ),
      [70, 0, 0x12, 0x34, 100],
    );
  });

  test('core.bluetooth.mio-output.boundaries.match-one-timing', () {
    const encoder = OmaoMioSignalFrameEncoder();
    expect(
      encoder.encode(
        DeviceSignal(
          levels: const {DeviceSignalOutput.vibration: 101},
          durationMs: 60000,
          delayMs: 101,
        ),
      ),
      [100, 0, 0xEA, 0x60, 100],
    );
    expect(
      encoder.encode(
        DeviceSignal(
          levels: const {DeviceSignalOutput.vibration: -1},
          durationMs: 60001,
          delayMs: -1,
        ),
      ),
      [0, 0, 0xEA, 0x61, 0],
    );
    expect(encoder.encode(DeviceSignal(levels: const {}, durationMs: 65534)), [
      0,
      0,
      0xFF,
      0xFE,
      0,
    ]);
    expect(encoder.encode(DeviceSignal(levels: const {}, durationMs: 65535)), [
      0,
      0,
      0xFF,
      0xFF,
      0,
    ]);
    expect(encoder.encode(DeviceSignal(levels: const {}, durationMs: 65536)), [
      0,
      0,
      0xFF,
      0xFF,
      0,
    ]);
    expect(encoder.encode(DeviceSignal(levels: const {}, durationMs: -1)), [
      0,
      0,
      0,
      0,
      0,
    ]);
  });

  test('core.bluetooth.mio-output.unsupported-channel.rejects-signal', () {
    const encoder = OmaoMioSignalFrameEncoder();
    expect(
      () => encoder.encode(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.vibration: 70,
            DeviceSignalOutput.swing: 0,
          },
        ),
      ),
      throwsArgumentError,
    );
  });
}
