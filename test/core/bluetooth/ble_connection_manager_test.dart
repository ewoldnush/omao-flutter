import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_platform_adapter.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';

void main() {
  test('writePayload returns false without a ready signal path', () async {
    final manager = BleConnectionManager(
      platform: _FakeBlePlatformAdapter(_FakeBlePlatformDevice()),
    );
    addTearDown(manager.dispose);

    final written = await manager.writePayload(Uint8List.fromList([1, 2, 3]));

    expect(written, isFalse);
  });

  test(
    'normal writes drop while busy and safety stop waits for the lane',
    () async {
      final firstWriteGate = Completer<void>();
      final characteristic = _FakeBlePlatformCharacteristic(
        writeGates: Queue<Completer<void>>()..add(firstWriteGate),
      );
      final manager = await _readyManager(characteristic);
      addTearDown(manager.dispose);

      final first = manager.writePayload(Uint8List.fromList([10]));
      await Future<void>.delayed(Duration.zero);
      expect(characteristic.writes, [
        <int>[10],
      ]);

      final busyNormal = await manager.writePayload(Uint8List.fromList([20]));
      final safetyStop = manager.writePayload(
        Uint8List.fromList([0]),
        isSafetyStop: true,
      );
      expect(busyNormal, isFalse);
      expect(characteristic.writes, [
        <int>[10],
      ]);

      firstWriteGate.complete();
      expect(await first, isTrue);
      expect(await safetyStop, isTrue);
      expect(characteristic.writes, [
        <int>[10],
        <int>[0],
      ]);
    },
  );

  test('disconnect cancels a queued safety stop and returns false', () async {
    final firstWriteGate = Completer<void>();
    final characteristic = _FakeBlePlatformCharacteristic(
      writeGates: Queue<Completer<void>>()..add(firstWriteGate),
    );
    final manager = await _readyManager(characteristic);
    addTearDown(manager.dispose);

    final activeWrite = manager.writePayload(Uint8List.fromList([10]));
    await Future<void>.delayed(Duration.zero);
    final queuedSafetyStop = manager.writePayload(
      Uint8List.fromList([0]),
      isSafetyStop: true,
    );

    await manager.requestDisconnect();
    expect(await queuedSafetyStop, isFalse);
    expect(characteristic.writes, [
      <int>[10],
    ]);

    firstWriteGate.complete();
    expect(await activeWrite, isFalse);
  });

  test('discovery failure disconnects and clears the failed session', () async {
    final device = _FakeBlePlatformDevice();
    final manager = BleConnectionManager(
      platform: _FakeBlePlatformAdapter(device),
    );
    addTearDown(manager.dispose);

    await expectLater(
      manager.requestConnect(
        const BleDevice(id: 'missing-write', name: 'OMAO fake', rssi: -42),
      ),
      throwsA(isA<StateError>()),
    );

    expect(device.disconnectCalls, 1);
    expect(manager.connectionState, BleConnectionState.disconnected);
    expect(manager.connectedDevice, isNull);
    expect(manager.isConnected, isFalse);
  });

  test(
    'a stale device disconnect cannot replace the newer ready session',
    () async {
      final firstCharacteristic = _FakeBlePlatformCharacteristic();
      final firstDevice = _readyDevice(firstCharacteristic);
      final secondCharacteristic = _FakeBlePlatformCharacteristic();
      final secondDevice = _readyDevice(secondCharacteristic);
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(
          firstDevice,
          devices: <String, _FakeBlePlatformDevice>{
            'first': firstDevice,
            'second': secondDevice,
          },
        ),
      );
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(id: 'first', name: 'OMAO first', rssi: -42),
      );
      await manager.requestConnect(
        const BleDevice(id: 'second', name: 'OMAO second', rssi: -43),
      );
      firstDevice.emitConnectionState(false);
      await Future<void>.delayed(Duration.zero);

      expect(manager.connectionState, BleConnectionState.ready);
      expect(manager.connectedDevice?.id, 'second');
      expect(await manager.writePayload(Uint8List.fromList([99])), isTrue);
      expect(firstCharacteristic.writes, isEmpty);
      expect(secondCharacteristic.writes, [
        <int>[99],
      ]);
    },
  );

  test(
    'user disconnect clears intent and does not reconnect on stale event',
    () async {
      final characteristic = _FakeBlePlatformCharacteristic();
      final device = _readyDevice(characteristic);
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
      );
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
      );
      await manager.requestDisconnect();
      device.emitConnectionState(false);
      await Future<void>.delayed(Duration.zero);

      expect(manager.hasConnectionIntent, isFalse);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(device.connectCalls, 1);
    },
  );
}

Future<BleConnectionManager> _readyManager(
  _FakeBlePlatformCharacteristic characteristic,
) async {
  final device = _FakeBlePlatformDevice(
    services: <BlePlatformService>[
      _FakeBlePlatformService(
        BleDeviceProtocol.serviceUuid,
        <BlePlatformCharacteristic>[characteristic],
      ),
    ],
  );
  final manager = BleConnectionManager(
    platform: _FakeBlePlatformAdapter(device),
  );
  await manager.requestConnect(
    const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
  );
  return manager;
}

_FakeBlePlatformDevice _readyDevice(
  _FakeBlePlatformCharacteristic characteristic,
) => _FakeBlePlatformDevice(
  services: <BlePlatformService>[
    _FakeBlePlatformService(
      BleDeviceProtocol.serviceUuid,
      <BlePlatformCharacteristic>[characteristic],
    ),
  ],
);

class _FakeBlePlatformAdapter implements BlePlatformAdapter {
  _FakeBlePlatformAdapter(
    this.device, {
    Map<String, _FakeBlePlatformDevice>? devices,
  }) : _devices = devices ?? <String, _FakeBlePlatformDevice>{};

  final _FakeBlePlatformDevice device;
  final Map<String, _FakeBlePlatformDevice> _devices;

  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();

  @override
  BlePlatformDevice deviceFromId(String id) => _devices[id] ?? device;

  @override
  Future<bool> get isSupported async => true;

  @override
  Stream<bool> get isScanning => const Stream<bool>.empty();

  @override
  bool get isScanningNow => false;

  @override
  Stream<List<ScanResult>> get scanResults =>
      const Stream<List<ScanResult>>.empty();

  @override
  Future<void> startScan({
    required Duration timeout,
    required bool androidUsesFineLocation,
  }) async {}

  @override
  Future<void> stopScan() async {}
}

class _FakeBlePlatformDevice implements BlePlatformDevice {
  _FakeBlePlatformDevice({List<BlePlatformService>? services})
    : _services = services ?? const <BlePlatformService>[];

  final List<BlePlatformService> _services;
  final StreamController<bool> _connectionStates =
      StreamController<bool>.broadcast();
  var _isConnected = false;
  var connectCalls = 0;
  var disconnectCalls = 0;

  @override
  Stream<bool> get connectionState => _connectionStates.stream;

  @override
  bool get isConnected => _isConnected;

  @override
  Future<void> connect({
    required bool autoConnect,
    required Duration timeout,
  }) async {
    connectCalls++;
    _isConnected = true;
  }

  @override
  Future<List<BlePlatformService>> discoverServices() async => _services;

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
    _isConnected = false;
    _connectionStates.add(false);
  }

  void emitConnectionState(bool connected) {
    _isConnected = connected;
    _connectionStates.add(connected);
  }
}

class _FakeBlePlatformService implements BlePlatformService {
  const _FakeBlePlatformService(this.uuid, this.characteristics);

  @override
  final String uuid;

  @override
  final List<BlePlatformCharacteristic> characteristics;
}

class _FakeBlePlatformCharacteristic implements BlePlatformCharacteristic {
  _FakeBlePlatformCharacteristic({Queue<Completer<void>>? writeGates})
    : _writeGates = writeGates ?? Queue<Completer<void>>();

  final Queue<Completer<void>> _writeGates;
  final List<List<int>> writes = <List<int>>[];

  @override
  Stream<List<int>> get lastValueStream => const Stream<List<int>>.empty();

  @override
  BlePlatformCharacteristicProperties get properties =>
      const BlePlatformCharacteristicProperties(
        writeWithoutResponse: false,
        read: false,
        notify: false,
      );

  @override
  String get uuid => BleDeviceProtocol.writeCharacteristicUuid;

  @override
  Future<List<int>> read() async => <int>[];

  @override
  Future<void> setNotifyValue(bool enabled) async {}

  @override
  Future<void> write(List<int> value, {required bool withoutResponse}) async {
    writes.add(List<int>.from(value));
    if (_writeGates.isNotEmpty) {
      await _writeGates.removeFirst().future;
    }
  }
}
