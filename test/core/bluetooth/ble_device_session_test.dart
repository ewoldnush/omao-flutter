import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile_resolver.dart';
import 'package:omao_app/core/bluetooth/ble_device_session.dart';
import 'package:omao_app/core/bluetooth/ble_platform_adapter.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/ble_signal_frame_encoder.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';

void main() {
  group('core.bluetooth.device-session', () {
    test('connect.confirms-required-gatt-profile', () async {
      final p = _P();
      final d = _D();
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );
      expect(await s.connect(), same(p));
      expect(s.state, BleDeviceSessionState.ready);
    });
    test('connect.rejects-missing-required-gatt-and-cleans', () async {
      final p = _P();
      final d = _D(service: 'X');
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );
      await expectLater(s.connect(), throwsA(isA<BleDeviceSessionException>()));
      expect(d.connected, isFalse);
      expect(
        s.failureReason,
        BleDeviceSessionFailureReason.missingRequiredService,
      );
    });
    test(
      'connect.rejects-missing-required-characteristic-and-cleans',
      () async {
        final p = _P();
        final d = _D(characteristicUuid: 'other');
        final s = BleDeviceSession(
          discoveredDevice: _found(p),
          device: d,
          resolver: BleDeviceProfileResolver([p]),
        );

        await expectLater(
          s.connect(),
          throwsA(isA<BleDeviceSessionException>()),
        );

        expect(
          s.failureReason,
          BleDeviceSessionFailureReason.missingRequiredCharacteristic,
        );
        expect(d.connected, isFalse);
      },
    );
    test('connect.rejects-missing-required-access-and-cleans', () async {
      final p = _P();
      final d = _D(
        properties: const BlePlatformCharacteristicProperties(
          read: true,
          writeWithoutResponse: false,
          notify: false,
        ),
      );
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );

      await expectLater(s.connect(), throwsA(isA<BleDeviceSessionException>()));

      expect(
        s.failureReason,
        BleDeviceSessionFailureReason.missingRequiredAccess,
      );
      expect(d.connected, isFalse);
    });
    test('connect.accepts-required-write-with-response', () async {
      final p = _P();
      final d = _D(
        properties: const BlePlatformCharacteristicProperties(
          read: true,
          write: true,
          writeWithoutResponse: false,
          notify: false,
        ),
      );
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );

      expect(await s.connect(), same(p));
      expect(s.state, BleDeviceSessionState.ready);
    });
    test('close.disconnects-and-clears-profile', () async {
      final p = _P();
      final d = _D();
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );
      await s.connect();
      await s.close();
      expect(s.confirmedProfile, isNull);
      expect(s.state, BleDeviceSessionState.closed);
    });
    test('connect.confirms-identity-read-expectation', () async {
      final p = _P(withIdentity: true);
      final d = _D(readValue: [1]);
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );
      expect(await s.connect(), same(p));
    });
    test('connect.identity-read-uses-service-characteristic-pair', () async {
      final p = _P(withIdentity: true);
      final d = _D(
        services: [
          _S('S', _C([1], uuid: 'C')),
          _S('other-service', _C([9], uuid: 'C')),
        ],
      );
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );

      expect(await s.connect(), same(p));
      expect(s.state, BleDeviceSessionState.ready);
    });
    test('connect.rejects-ambiguous-profiles-and-cleans', () async {
      final first = _P();
      final second = _P(id: 'second');
      final d = _D();
      final s = BleDeviceSession(
        discoveredDevice: _found(first, [first, second]),
        device: d,
        resolver: BleDeviceProfileResolver([first, second]),
      );
      await expectLater(s.connect(), throwsA(isA<BleDeviceSessionException>()));
      expect(d.connected, isFalse);
      expect(s.failureReason, BleDeviceSessionFailureReason.ambiguousProfile);
    });
    test('connect.rejects-after-session-closed', () async {
      final p = _P();
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: _D(),
        resolver: BleDeviceProfileResolver([p]),
      );
      await s.close();
      await expectLater(s.connect(), throwsA(isA<BleDeviceSessionException>()));
    });
    test('state-stream.emits-connection-snapshot', () async {
      final p = _P();
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: _D(),
        resolver: BleDeviceProfileResolver([p]),
      );
      final snapshots = s.states.take(2).toList();
      await s.connect();
      expect((await snapshots).map((snapshot) => snapshot.state), [
        BleDeviceSessionState.connecting,
        BleDeviceSessionState.ready,
      ]);
      expect(s.snapshot.confirmedProfile, same(p));
    });
    test('connect.gatt-discovery-failure-reports-structured-reason', () async {
      final p = _P();
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: _D(discoverError: StateError('discover failed')),
        resolver: BleDeviceProfileResolver([p]),
      );
      await expectLater(s.connect(), throwsA(isA<BleDeviceSessionException>()));
      expect(s.snapshot.state, BleDeviceSessionState.failed);
      expect(
        s.snapshot.failureReason,
        BleDeviceSessionFailureReason.gattDiscoveryFailed,
      );
    });
    test(
      'connect.gatt-discovery-timeout-cleans-up-instead-of-staying-connecting',
      () async {
        final p = _P();
        final d = _D(
          discoverFuture: Completer<List<BlePlatformService>>().future,
        );
        final s = BleDeviceSession(
          discoveredDevice: _found(p),
          device: d,
          resolver: BleDeviceProfileResolver([p]),
          gattOperationTimeout: const Duration(milliseconds: 1),
        );

        await expectLater(
          s.connect(),
          throwsA(isA<BleDeviceSessionException>()),
        );

        expect(s.snapshot.state, BleDeviceSessionState.failed);
        expect(
          s.snapshot.failureReason,
          BleDeviceSessionFailureReason.gattDiscoveryFailed,
        );
        expect(d.connected, isFalse);
      },
    );
    test('connect.link-failure-reports-structured-reason', () async {
      final p = _P();
      final d = _D(connectError: StateError('link failed'));
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );

      await expectLater(s.connect(), throwsA(isA<BleDeviceSessionException>()));

      expect(s.snapshot.state, BleDeviceSessionState.failed);
      expect(
        s.snapshot.failureReason,
        BleDeviceSessionFailureReason.linkFailed,
      );
      expect(d.connected, isFalse);
    });
    test('connect.rejects-identity-mismatch-and-cleans', () async {
      final p = _P(withIdentity: true);
      final d = _D(readValue: [9]);
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );

      await expectLater(s.connect(), throwsA(isA<BleDeviceSessionException>()));

      expect(s.failureReason, BleDeviceSessionFailureReason.identityMismatch);
      expect(d.connected, isFalse);
    });
    test('connect.rejects-identity-read-failure-and-cleans', () async {
      final p = _P(withIdentity: true);
      final d = _D(readError: StateError('read failed'));
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );

      await expectLater(s.connect(), throwsA(isA<BleDeviceSessionException>()));

      expect(s.failureReason, BleDeviceSessionFailureReason.identityReadFailed);
      expect(d.connected, isFalse);
    });
    test('connection.link-loss-reports-terminal-snapshot', () async {
      final p = _P();
      final d = _D();
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );
      await s.connect();
      d.emitConnection(false);
      await Future<void>.delayed(Duration.zero);
      expect(s.snapshot.state, BleDeviceSessionState.failed);
      expect(s.snapshot.failureReason, BleDeviceSessionFailureReason.linkLost);
    });
    test('connect.ready-reuses-confirmed-profile', () async {
      final p = _P();
      final d = _D();
      final s = BleDeviceSession(
        discoveredDevice: _found(p),
        device: d,
        resolver: BleDeviceProfileResolver([p]),
      );
      await s.connect();
      expect(await s.connect(), same(p));
      expect(d.connectCalls, 1);
    });
  });
}

BleDiscoveredDevice _found(_P p, [List<_P>? candidates]) => BleDiscoveredDevice(
  device: const BleDevice(id: 'd', name: 'n', rssi: -1),
  advertisement: BleScanAdvertisement(deviceId: 'd', name: 'n', rssi: -1),
  candidateProfiles: candidates ?? [p],
);

class _P implements BleDeviceProfile {
  @override
  final BleDeviceProfileConfig configuration;

  _P({String id = 'p', bool withIdentity = false})
    : configuration = BleDeviceProfileConfig(
        id: id,
        modelName: 'p',
        characteristics: {
          BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
            serviceUuid: 'S',
            characteristicUuid: 'C',
            access: {BleGattAccess.write},
            required: true,
          ),
        },
        matchRule: BleDeviceMatchRule(
          requiredServiceUuids: ['S'],
          readExpectations:
              withIdentity
                  ? [
                    BleCharacteristicReadExpectation(
                      serviceUuid: 'S',
                      characteristicUuid: 'C',
                      expectedValue: [1],
                    ),
                  ]
                  : [],
        ),
      );
  @override
  String get id => 'p';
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

class _D implements BlePlatformDevice {
  _D({
    this.service = 'S',
    this.characteristicUuid = 'C',
    List<int> readValue = const [],
    this.readError,
    this.discoverError,
    this.discoverFuture,
    this.connectError,
    this.services,
    BlePlatformCharacteristicProperties? properties,
  }) : c = _C(
         readValue,
         uuid: characteristicUuid,
         properties:
             properties ??
             const BlePlatformCharacteristicProperties(
               writeWithoutResponse: true,
               read: true,
               notify: false,
             ),
         readError: readError,
       );
  final String service;
  final String characteristicUuid;
  final Object? readError;
  final Object? discoverError;
  final Future<List<BlePlatformService>>? discoverFuture;
  final Object? connectError;
  final List<BlePlatformService>? services;
  bool connected = false;
  var connectCalls = 0;
  final _C c;
  final _connections = StreamController<bool>.broadcast();
  @override
  bool get isConnected => connected;
  @override
  Stream<bool> get connectionState => _connections.stream;
  @override
  Future<void> connect({
    required bool autoConnect,
    required Duration timeout,
  }) async {
    connectCalls++;
    if (connectError case final Object error) throw error;
    connected = true;
  }

  @override
  Future<void> disconnect() async {
    connected = false;
  }

  @override
  Future<List<BlePlatformService>> discoverServices() async {
    if (discoverError case final Object error) throw error;
    if (discoverFuture case final Future<List<BlePlatformService>> future) {
      return future;
    }
    return services ?? [_S(service, c)];
  }

  void emitConnection(bool value) {
    connected = value;
    _connections.add(value);
  }
}

class _S implements BlePlatformService {
  _S(this.uuid, this.c);
  @override
  final String uuid;
  final _C c;
  @override
  List<BlePlatformCharacteristic> get characteristics => [c];
}

class _C implements BlePlatformCharacteristic {
  _C(
    this.value, {
    required this.uuid,
    this.properties = const BlePlatformCharacteristicProperties(
      writeWithoutResponse: true,
      read: true,
      notify: false,
    ),
    this.readError,
  });
  final List<int> value;
  final Object? readError;
  @override
  final String uuid;
  @override
  final BlePlatformCharacteristicProperties properties;
  @override
  Stream<List<int>> get lastValueStream => const Stream.empty();
  @override
  Future<List<int>> read() async {
    if (readError case final Object error) throw error;
    return value;
  }

  @override
  Future<void> setNotifyValue(bool e) async {}
  @override
  Future<void> write(List<int> v, {required bool withoutResponse}) async {}
}
