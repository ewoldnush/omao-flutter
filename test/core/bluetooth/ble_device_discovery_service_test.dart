import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile_catalog.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile_resolver.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/ble_signal_frame_encoder.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';

void main() {
  group('core.bluetooth.discovery', () {
    tearDown(() async {
      await Future.wait(_Source.open.map((source) => source.close()));
      _Source.open.clear();
    });
    test('advertisement.filters-by-profile-name', () async {
      final source = _Source();
      final values =
          _service(source).discover(const BleScanRequest()).take(1).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(_ad('a', 'OMAO-ONE'));
      await source.close();
      final result = (await values).single.single;
      expect(result.device.name, 'OMAO-ONE');
    });
    test('advertisement.retains-without-service-uuids', () async {
      final source = _Source();
      final values =
          _service(source).discover(const BleScanRequest()).take(1).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(_ad('a', 'OMAO-ONE'));
      await source.close();
      expect((await values).single.single.candidateProfiles, hasLength(1));
    });
    test('advertisement.mio-empty-name-is-not-a-candidate', () async {
      final source = _Source();
      final service = BleDeviceDiscoveryService(
        scanner: source,
        resolver: BleDeviceProfileResolver(createSupportedBleDeviceProfiles()),
      );
      final values = service.discover(const BleScanRequest()).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(_ad('empty', ''));
<<<<<<< Updated upstream
      await source.close();
      expect(await values, isEmpty);
=======
      final result = (await values).single.single;
      expect(result.device.id, 'empty');
      expect(result.advertisement.serviceUuids, isEmpty);
      expect(result.candidateProfiles.map((profile) => profile.id), [
        'omao.single-motor.v1',
      ]);
>>>>>>> Stashed changes
    });
    test(
      'advertisement.omao-one-exact-name-filtering-keeps-unconstrained-facts',
      () async {
        final source = _Source();
        final values =
            _service(source).discover(const BleScanRequest()).take(1).toList();
        await Future<void>.delayed(Duration.zero);
        source.add(_ad('suffix', 'OMAO-ONE-TEST'));
        source.add(_ad('empty', ''));
        source.add(
          _ad(
            'exact',
            'OMAO-ONE',
            manufacturerData: const <int, List<int>>{
              999: <int>[0xDE, 0xAD],
            },
          ),
        );
        await source.close();

        final result = (await values).single;
        expect(result, hasLength(1));
        expect(result.single.device.id, 'exact');
        expect(result.single.advertisement.serviceUuids, isEmpty);
        expect(result.single.advertisement.manufacturerData, {
          999: <int>[0xDE, 0xAD],
        });
      },
    );
    test('advertisement.enforces-required-manufacturer-evidence', () async {
      final source = _Source();
      final strict = _profile('strict', manufacturerId: 7);
      final service = BleDeviceDiscoveryService(
        scanner: source,
        resolver: BleDeviceProfileResolver([strict]),
      );
      final values = service.discover(const BleScanRequest()).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(_ad('a', 'OMAO-ONE'));
      await Future<void>.delayed(Duration.zero);
      await source.close();
      expect(await values, isEmpty);
    });
    test('devices.deduplicates-and-updates-observation', () async {
      final source = _Source();
      final values =
          _service(source).discover(const BleScanRequest()).take(2).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(_ad('a', 'OMAO-ONE', rssi: -50));
      source.add(_ad('a', 'OMAO-ONE', rssi: -30));
      await source.close();
      final snapshots = await values;
      expect(snapshots.last, hasLength(1));
      expect(snapshots.last.single.device.rssi, -30);
    });
    test('candidates.preserves-ambiguous-profiles', () async {
      final source = _Source();
      final service = BleDeviceDiscoveryService(
        scanner: source,
        resolver: BleDeviceProfileResolver([_profile('a'), _profile('b')]),
      );
      final values = service.discover(const BleScanRequest()).take(1).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(_ad('a', 'OMAO-ONE'));
      await source.close();
      expect((await values).single.single.candidateProfiles, hasLength(2));
    });
    test('candidate.excludes-core-discovery-details', () async {
      final source = _Source();
      final values =
          _service(source).discover(const BleScanRequest()).take(1).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(_ad('a', 'OMAO-ONE', rssi: -31));
      await source.close();

      final discovered = (await values).single.single;
      final candidate = discovered.candidate;

      expect(candidate.device, same(discovered.device));
      expect(candidate.device.id, 'a');
      expect(candidate.device.name, 'OMAO-ONE');
      expect(candidate.device.rssi, -31);
    });

    test('lifecycle.releases-scanner-on-normal-completion', () async {
      final source = _Source();
      final values = _service(source).discover(const BleScanRequest()).toList();
      await Future<void>.delayed(Duration.zero);
      await source.close();
      await values;

      expect(source.stopCalls, 1);
    });

    test('lifecycle.releases-scanner-on-cancel', () async {
      final source = _Source();
      final values =
          _service(source).discover(const BleScanRequest()).take(1).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(_ad('a', 'OMAO-ONE'));
      await values;

      expect(source.stopCalls, 1);
      await source.close();
    });

    test('lifecycle.releases-scanner-on-error', () async {
      final source = _Source();
      final values = _service(source).discover(const BleScanRequest()).toList();
      await Future<void>.delayed(Duration.zero);
      source.addError(StateError('scan failed'));

      await expectLater(values, throwsStateError);
      expect(source.stopCalls, 1);
    });
  });
}

BleDeviceDiscoveryService _service(_Source source) => BleDeviceDiscoveryService(
  scanner: source,
  resolver: BleDeviceProfileResolver([_profile('one')]),
);

_Profile _profile(String id, {int? manufacturerId}) => _Profile(
  BleDeviceProfileConfig(
    id: id,
    modelName: id,
    signalEndpoints: const BleSignalEndpoints(
      serviceUuid: 's',
      writeCharacteristicUuid: 'w',
    ),
    matchRule: BleDeviceMatchRule(
      deviceNames: ['OMAO-ONE'],
      manufacturerId: manufacturerId,
      requiredServiceUuids: ['s'],
    ),
  ),
);

BleScanAdvertisement _ad(
  String id,
  String name, {
  int rssi = -40,
  Map<int, List<int>> manufacturerData = const <int, List<int>>{},
  Iterable<String> serviceUuids = const <String>[],
}) => BleScanAdvertisement(
  deviceId: id,
  name: name,
  rssi: rssi,
  manufacturerData: manufacturerData,
  serviceUuids: serviceUuids,
);

class _Source implements BleScanSource {
  _Source() {
    open.add(this);
  }

  static final open = <_Source>[];
  final _controller = StreamController<BleScanAdvertisement>.broadcast();
  var stopCalls = 0;
  @override
  Stream<BleScanAdvertisement> scan(BleScanRequest request) =>
      _controller.stream;
  @override
  Future<void> stop() async => stopCalls++;
  Future<void> close() =>
      _controller.isClosed ? Future<void>.value() : _controller.close();

  void add(BleScanAdvertisement value) => _controller.add(value);
  void addError(Object error) => _controller.addError(error);
}

class _Profile implements BleDeviceProfile {
  const _Profile(this.configuration);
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
