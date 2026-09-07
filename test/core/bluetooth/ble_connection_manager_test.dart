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

  test(
    'three write failures rediscover the signal path while link is alive',
    () async {
      final characteristic = _FakeBlePlatformCharacteristic(
        writeErrors:
            Queue<Object>()..addAll(<Object>[
              StateError('one'),
              StateError('two'),
              StateError('three'),
            ]),
      );
      final device = _readyDevice(characteristic);
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        signalPathRecoveryDelays: const <Duration>[Duration.zero],
        recoveryDelay: (_) async {},
      );
      addTearDown(manager.dispose);
      await manager.requestConnect(
        const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
      );

      for (var index = 0; index < 3; index++) {
        expect(
          await manager.writePayload(Uint8List.fromList([index + 1])),
          isFalse,
        );
      }
      await Future<void>.delayed(Duration.zero);

      expect(device.discoverServicesCalls, 2);
      expect(manager.connectionState, BleConnectionState.ready);
      expect(manager.isConnected, isTrue);
    },
  );

  test('recovery is bounded by the current user connection intent', () async {
    final characteristic = _FakeBlePlatformCharacteristic(
      writeErrors:
          Queue<Object>()..addAll(
            List<Object>.generate(12, (index) => StateError('failure $index')),
          ),
    );
    final device = _readyDevice(characteristic);
    final manager = BleConnectionManager(
      platform: _FakeBlePlatformAdapter(device),
      signalPathRecoveryDelays: const <Duration>[Duration.zero],
      recoveryDelay: (_) async {},
    );
    addTearDown(manager.dispose);
    await manager.requestConnect(
      const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
    );

    for (var cycle = 0; cycle < 4; cycle++) {
      for (var write = 0; write < 3; write++) {
        expect(
          await manager.writePayload(Uint8List.fromList([cycle, write])),
          isFalse,
        );
      }
      await Future<void>.delayed(Duration.zero);
    }

    expect(manager.hasConnectionIntent, isFalse);
    expect(manager.connectionState, BleConnectionState.disconnected);
    expect(device.disconnectCalls, 1);
  });

  test(
    'scan filters non-targets, deduplicates by id and cleans up on cancel',
    () async {
      final adapter = _FakeBlePlatformAdapter(_FakeBlePlatformDevice());
      final manager = BleConnectionManager(platform: adapter);
      addTearDown(manager.dispose);

      final subscription = manager.scanDevices().listen((_) {});
      await adapter.startScanStarted.future;
      // Production clears any previous plugin scan before starting this one.
      expect(adapter.stopScanCalls, 1);
      adapter.emitScanResults(<ScanResult>[
        _scanResult(id: 'target', name: 'OMAO One', rssi: -60),
        _scanResult(id: 'other', name: 'Unrelated', rssi: -40),
        _scanResult(id: 'target', name: 'OMAO One', rssi: -30),
      ]);
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(adapter.stopScanCalls, 2);

      final emissions = <List<BleDevice>>[];
      final collectingAdapter = _FakeBlePlatformAdapter(
        _FakeBlePlatformDevice(),
      );
      final collectingManager = BleConnectionManager(
        platform: collectingAdapter,
      );
      addTearDown(collectingManager.dispose);
      final collected = collectingManager.scanDevices().toList();
      await collectingAdapter.startScanStarted.future;
      collectingAdapter.emitScanResults(<ScanResult>[
        _scanResult(id: 'target', name: 'OMAO One', rssi: -60),
        _scanResult(id: 'other', name: 'Unrelated', rssi: -40),
        _scanResult(id: 'target', name: 'OMAO One', rssi: -30),
      ]);
      collectingAdapter.emitScanning(false);
      emissions.addAll(await collected);

      expect(emissions.last, [
        const BleDevice(id: 'target', name: 'OMAO One', rssi: -30),
      ]);
    },
  );

  test(
    'scan error stops the active scan and closes with the original error',
    () async {
      final adapter = _FakeBlePlatformAdapter(_FakeBlePlatformDevice());
      final manager = BleConnectionManager(platform: adapter);
      addTearDown(manager.dispose);

      final completed = manager.scanDevices().drain<void>();
      await adapter.startScanStarted.future;
      final error = StateError('scan failed');
      adapter.emitScanError(error);

      await expectLater(completed, throwsA(same(error)));
      expect(adapter.stopScanCalls, 2);
    },
  );

  test('device info reads, notifications and merges values', () async {
    final battery = _FakeBlePlatformCharacteristic(
      uuid: BleDeviceProtocol.batteryCharacteristicUuid,
      properties: const BlePlatformCharacteristicProperties(
        writeWithoutResponse: false,
        read: true,
        notify: true,
      ),
      readValue: <int>[75],
    );
    final deviceName = _FakeBlePlatformCharacteristic(
      uuid: BleDeviceProtocol.deviceNameCharacteristicUuid,
      properties: const BlePlatformCharacteristicProperties(
        writeWithoutResponse: false,
        read: true,
        notify: false,
      ),
      readValue: 'Device name'.codeUnits,
    );
    final currentGear = _infoCharacteristic(
      '0000F220-0000-1000-8000-00805F9B34FB',
      <int>[3],
    );
    final vibrationType = _infoCharacteristic(
      BleDeviceProtocol.vibrationTypeCharacteristicUuid,
      <int>[4],
    );
    final remainingTime = _infoCharacteristic(
      BleDeviceProtocol.remainingTimeCharacteristicUuid,
      <int>[5],
    );
    final controlSource = _infoCharacteristic(
      BleDeviceProtocol.controlSourceCharacteristicUuid,
      <int>[6],
    );
    final write = _FakeBlePlatformCharacteristic();
    final device = _FakeBlePlatformDevice(
      services: <BlePlatformService>[
        _FakeBlePlatformService(
          BleDeviceProtocol.serviceUuid,
          <BlePlatformCharacteristic>[
            write,
            battery,
            deviceName,
            currentGear,
            vibrationType,
            remainingTime,
            controlSource,
          ],
        ),
      ],
    );
    final manager = BleConnectionManager(
      platform: _FakeBlePlatformAdapter(device),
    );
    addTearDown(manager.dispose);

    await manager.requestConnect(
      const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
    );
    expect(manager.lastDeviceInfo, <String, dynamic>{
      'deviceName': 'Device name',
      'batteryLevel': 75,
      'currentGear': <int>[3],
      'vibrationType': 4,
      'remainingTime': 5,
      'controlSource': 6,
    });

    battery.emitValue(<int>[88]);
    await Future<void>.delayed(Duration.zero);
    expect(manager.lastDeviceInfo['batteryLevel'], 88);
    expect(manager.lastDeviceInfo['currentGear'], <int>[3]);
  });
}

ScanResult _scanResult({
  required String id,
  required String name,
  required int rssi,
}) => ScanResult(
  device: BluetoothDevice.fromId(id),
  advertisementData: AdvertisementData(
    advName: name,
    txPowerLevel: null,
    appearance: null,
    connectable: true,
    manufacturerData: const <int, List<int>>{},
    serviceData: const <Guid, List<int>>{},
    serviceUuids: const <Guid>[],
  ),
  rssi: rssi,
  timeStamp: DateTime(2026),
);

_FakeBlePlatformCharacteristic _infoCharacteristic(
  String uuid,
  List<int> value,
) => _FakeBlePlatformCharacteristic(
  uuid: uuid,
  properties: const BlePlatformCharacteristicProperties(
    writeWithoutResponse: false,
    read: true,
    notify: false,
  ),
  readValue: value,
);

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
  final StreamController<List<ScanResult>> _scanResults =
      StreamController<List<ScanResult>>.broadcast();
  final StreamController<bool> _scanning = StreamController<bool>.broadcast();
  final Completer<void> startScanStarted = Completer<void>();
  var _isScanningNow = false;
  var stopScanCalls = 0;

  @override
  Stream<BluetoothAdapterState> get adapterState =>
      Stream<BluetoothAdapterState>.value(BluetoothAdapterState.on);

  @override
  BlePlatformDevice deviceFromId(String id) => _devices[id] ?? device;

  @override
  Future<bool> get isSupported async => true;

  @override
  Stream<bool> get isScanning => _scanning.stream;

  @override
  bool get isScanningNow => _isScanningNow;

  @override
  Stream<List<ScanResult>> get scanResults => _scanResults.stream;

  @override
  Future<void> startScan({
    required Duration timeout,
    required bool androidUsesFineLocation,
  }) async {
    _isScanningNow = true;
    _scanning.add(true);
    startScanStarted.complete();
  }

  @override
  Future<void> stopScan() async {
    stopScanCalls++;
    _isScanningNow = false;
    _scanning.add(false);
  }

  void emitScanResults(List<ScanResult> results) => _scanResults.add(results);

  void emitScanError(Object error) => _scanResults.addError(error);

  void emitScanning(bool scanning) {
    _isScanningNow = scanning;
    _scanning.add(scanning);
  }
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
  var discoverServicesCalls = 0;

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
  Future<List<BlePlatformService>> discoverServices() async {
    discoverServicesCalls++;
    return _services;
  }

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
  _FakeBlePlatformCharacteristic({
    String? uuid,
    BlePlatformCharacteristicProperties? properties,
    List<int>? readValue,
    Queue<Completer<void>>? writeGates,
    Queue<Object>? writeErrors,
  }) : _uuid = uuid ?? BleDeviceProtocol.writeCharacteristicUuid,
       _properties =
           properties ??
           const BlePlatformCharacteristicProperties(
             writeWithoutResponse: false,
             read: false,
             notify: false,
           ),
       _readValue = readValue ?? <int>[],
       _writeGates = writeGates ?? Queue<Completer<void>>(),
       _writeErrors = writeErrors ?? Queue<Object>();

  final String _uuid;
  final BlePlatformCharacteristicProperties _properties;
  final List<int> _readValue;
  final Queue<Completer<void>> _writeGates;
  final Queue<Object> _writeErrors;
  final List<List<int>> writes = <List<int>>[];
  final StreamController<List<int>> _values =
      StreamController<List<int>>.broadcast();

  @override
  Stream<List<int>> get lastValueStream => _values.stream;

  @override
  BlePlatformCharacteristicProperties get properties => _properties;

  @override
  String get uuid => _uuid;

  @override
  Future<List<int>> read() async => List<int>.from(_readValue);

  @override
  Future<void> setNotifyValue(bool enabled) async {}

  @override
  Future<void> write(List<int> value, {required bool withoutResponse}) async {
    writes.add(List<int>.from(value));
    if (_writeErrors.isNotEmpty) {
      throw _writeErrors.removeFirst();
    }
    if (_writeGates.isNotEmpty) {
      await _writeGates.removeFirst().future;
    }
  }

  void emitValue(List<int> value) => _values.add(value);
}
