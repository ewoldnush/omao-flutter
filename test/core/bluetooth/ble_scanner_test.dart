import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_platform_adapter.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';

void main() {
  group('core.bluetooth.scanner', () {
    test('emits-immutable-raw-advertisement-facts', () async {
      final adapter = _FakeBlePlatformAdapter();
      final scanner = BleScanner(platform: adapter);
      final advertisements =
          scanner.scan(const BleScanRequest()).take(1).toList();

      await adapter.startScanStarted.future;
      adapter.emitResults(<ScanResult>[
        _scanResult(
          id: 'device-a',
          name: 'OMAO-MIO',
          rssi: -41,
          manufacturerData: <int, List<int>>{
            511: <int>[0x10, 0x20],
          },
          serviceUuids: <Guid>[Guid('180F')],
          serviceData: <Guid, List<int>>{
            Guid('F001'): <int>[0x07],
          },
        ),
      ]);

      final advertisement = (await advertisements).single;
      expect(advertisement.deviceId, 'device-a');
      expect(advertisement.name, 'OMAO-MIO');
      expect(advertisement.rssi, -41);
      expect(advertisement.manufacturerData, <int, List<int>>{
        511: <int>[0x10, 0x20],
      });
      expect(advertisement.serviceUuids, <String>[
        '0000180f-0000-1000-8000-00805f9b34fb',
      ]);
      expect(advertisement.serviceData, <String, List<int>>{
        '0000f001-0000-1000-8000-00805f9b34fb': <int>[0x07],
      });
      expect(
        () => advertisement.manufacturerData[511]!.add(0x30),
        throwsUnsupportedError,
      );
      expect(
        () => advertisement.serviceUuids.add('another-service'),
        throwsUnsupportedError,
      );
    });

    test('does-not-apply-profile-name-or-service-filtering', () async {
      final adapter = _FakeBlePlatformAdapter();
      final scanner = BleScanner(platform: adapter);
      final advertisements =
          scanner.scan(const BleScanRequest()).take(1).toList();

      await adapter.startScanStarted.future;
      adapter.emitResults(<ScanResult>[
        _scanResult(
          id: 'unfiltered-device',
          name: 'OMAO-ONE-TEST',
          rssi: -55,
          manufacturerData: const <int, List<int>>{
            999: <int>[0xDE, 0xAD],
          },
          serviceUuids: const <Guid>[],
          serviceData: const <Guid, List<int>>{},
        ),
      ]);

      final advertisement = (await advertisements).single;
      expect(advertisement.name, 'OMAO-ONE-TEST');
      expect(advertisement.serviceUuids, isEmpty);
      expect(advertisement.manufacturerData, {
        999: <int>[0xDE, 0xAD],
      });
    });

    test('rejects-unsupported-or-disabled-adapter-before-starting', () async {
      final unsupported = _FakeBlePlatformAdapter(isSupported: false);
      final disabled = _FakeBlePlatformAdapter(
        adapterState: BluetoothAdapterState.off,
      );

      await expectLater(
        BleScanner(
          platform: unsupported,
        ).scan(const BleScanRequest()).drain<void>(),
        throwsA(isA<BleScannerException>()),
      );
      await expectLater(
        BleScanner(
          platform: disabled,
        ).scan(const BleScanRequest()).drain<void>(),
        throwsA(isA<BleScannerException>()),
      );
      expect(unsupported.startScanCalls, 0);
      expect(disabled.startScanCalls, 0);
    });

    test('closes-when-platform-scan-finishes-and-stop-delegates', () async {
      final adapter = _FakeBlePlatformAdapter();
      final scanner = BleScanner(platform: adapter);
      final completed = scanner.scan(const BleScanRequest()).toList();

      await adapter.startScanStarted.future;
      expect(scanner.isScanning, isTrue);
      adapter.emitScanning(false);
      expect(await completed, isEmpty);
      expect(scanner.isScanning, isFalse);

      await scanner.stop();
      expect(adapter.stopScanCalls, 1);
    });

    test('propagates-scan-errors-and-stops-the-active-scan', () async {
      final adapter = _FakeBlePlatformAdapter();
      final scanner = BleScanner(platform: adapter);
      final completed = scanner.scan(const BleScanRequest()).drain<void>();

      await adapter.startScanStarted.future;
      final error = StateError('scan failed');
      adapter.emitError(error);

      await expectLater(completed, throwsA(same(error)));
      expect(adapter.stopScanCalls, 1);
    });

    test('rejects-a-second-active-scan', () async {
      final adapter = _FakeBlePlatformAdapter();
      final scanner = BleScanner(platform: adapter);
      final first = scanner.scan(const BleScanRequest()).listen((_) {});

      await adapter.startScanStarted.future;
      await expectLater(
        scanner.scan(const BleScanRequest()).drain<void>(),
        throwsA(isA<StateError>()),
      );
      await first.cancel();
      expect(adapter.stopScanCalls, 1);
    });

    test('forwards-request-options', () async {
      final adapter = _FakeBlePlatformAdapter();
      final subscription = BleScanner(platform: adapter)
          .scan(
            const BleScanRequest(
              timeout: Duration(seconds: 23),
              androidUsesFineLocation: false,
            ),
          )
          .listen((_) {});

      await adapter.startScanStarted.future;
      expect(adapter.lastTimeout, const Duration(seconds: 23));
      expect(adapter.lastAndroidUsesFineLocation, isFalse);
      await subscription.cancel();
    });

    test('waits-for-known-adapter-state', () async {
      final adapter = _FakeBlePlatformAdapter(adapterState: null);
      final subscription = BleScanner(
        platform: adapter,
      ).scan(const BleScanRequest()).listen((_) {});

      await adapter.adapterStateListened.future;
      adapter.emitAdapterState(BluetoothAdapterState.unknown);
      await Future<void>.delayed(Duration.zero);
      expect(adapter.startScanCalls, 0);

      adapter.emitAdapterState(BluetoothAdapterState.on);
      await adapter.startScanStarted.future;
      expect(adapter.startScanCalls, 1);
      await subscription.cancel();

      final disabled = _FakeBlePlatformAdapter(adapterState: null);
      final failed =
          BleScanner(
            platform: disabled,
          ).scan(const BleScanRequest()).drain<void>();
      await disabled.adapterStateListened.future;
      disabled.emitAdapterState(BluetoothAdapterState.off);
      await expectLater(failed, throwsA(isA<BleScannerException>()));
      expect(disabled.startScanCalls, 0);
    });

    test('start-failure.propagates-and-releases-resources', () async {
      final error = StateError('start failed');
      final adapter = _FakeBlePlatformAdapter(startScanError: error);
      final scanner = BleScanner(platform: adapter);

      await expectLater(
        scanner.scan(const BleScanRequest()).drain<void>(),
        throwsA(same(error)),
      );
      expect(adapter.hasScanResultsListener, isFalse);
      expect(adapter.hasScanningListener, isFalse);

      adapter.startScanError = null;
      final retry = scanner.scan(const BleScanRequest()).listen((_) {});
      await adapter.startScanStarted.future;
      await retry.cancel();
    });

    test('stop-active-scan.closes-stream-and-ignores-late-results', () async {
      final adapter = _FakeBlePlatformAdapter();
      final scanner = BleScanner(platform: adapter);
      final results = scanner.scan(const BleScanRequest()).toList();

      await adapter.startScanStarted.future;
      await scanner.stop();
      adapter.emitResults(<ScanResult>[
        _scanResult(
          id: 'late-device',
          name: 'late',
          rssi: -20,
          manufacturerData: const <int, List<int>>{},
          serviceUuids: const <Guid>[],
          serviceData: const <Guid, List<int>>{},
        ),
      ]);

      expect(await results, isEmpty);
      expect(adapter.stopScanCalls, 1);
      expect(adapter.hasScanResultsListener, isFalse);
      expect(adapter.hasScanningListener, isFalse);
    });

    test('rejects-overlapping-start-before-platform-state-updates', () async {
      final delayedStart = Completer<void>();
      final adapter = _FakeBlePlatformAdapter(startScanCompleter: delayedStart);
      final scanner = BleScanner(platform: adapter);
      final first = scanner.scan(const BleScanRequest()).listen((_) {});

      await adapter.startScanStarted.future;
      await expectLater(
        scanner.scan(const BleScanRequest()).drain<void>(),
        throwsA(isA<StateError>()),
      );
      expect(adapter.startScanCalls, 1);

      delayedStart.complete();
      await first.cancel();
    });

    test('falls-back-to-platform-name-when-advertisement-name-empty', () {
      expect(
        BleScanAdvertisement.resolveName(
          advertisedName: '',
          platformName: 'OMAO One',
        ),
        'OMAO One',
      );
      expect(
        BleScanAdvertisement.resolveName(
          advertisedName: 'OMAO MIO',
          platformName: 'OMAO One',
        ),
        'OMAO MIO',
      );
    });
  });
}

ScanResult _scanResult({
  required String id,
  required String name,
  required int rssi,
  required Map<int, List<int>> manufacturerData,
  required List<Guid> serviceUuids,
  required Map<Guid, List<int>> serviceData,
}) => ScanResult(
  device: BluetoothDevice.fromId(id),
  advertisementData: AdvertisementData(
    advName: name,
    txPowerLevel: null,
    appearance: null,
    connectable: true,
    manufacturerData: manufacturerData,
    serviceData: serviceData,
    serviceUuids: serviceUuids,
  ),
  rssi: rssi,
  timeStamp: DateTime(2026),
);

class _FakeBlePlatformAdapter implements BlePlatformAdapter {
  _FakeBlePlatformAdapter({
    bool isSupported = true,
    BluetoothAdapterState? adapterState = BluetoothAdapterState.on,
    this.startScanError,
    this.startScanCompleter,
  }) : _isSupported = isSupported,
       _adapterState = adapterState;

  final bool _isSupported;
  final BluetoothAdapterState? _adapterState;
  final StreamController<List<ScanResult>> _results =
      StreamController<List<ScanResult>>.broadcast();
  final StreamController<bool> _scanning = StreamController<bool>.broadcast();
  final StreamController<BluetoothAdapterState> _adapterStates =
      StreamController<BluetoothAdapterState>.broadcast();
  final Completer<void> startScanStarted = Completer<void>();
  final Completer<void> adapterStateListened = Completer<void>();
  Object? startScanError;
  final Completer<void>? startScanCompleter;
  var _isScanningNow = false;
  var startScanCalls = 0;
  var stopScanCalls = 0;
  Duration? lastTimeout;
  bool? lastAndroidUsesFineLocation;

  @override
  BlePlatformDevice deviceFromId(String id) => throw UnimplementedError();

  @override
  Stream<BluetoothAdapterState> get adapterState {
    if (!adapterStateListened.isCompleted) {
      adapterStateListened.complete();
    }
    final adapterState = _adapterState;
    return adapterState == null
        ? _adapterStates.stream
        : Stream<BluetoothAdapterState>.value(adapterState);
  }

  @override
  Future<bool> get isSupported async => _isSupported;

  @override
  bool get isScanningNow => _isScanningNow;

  @override
  Stream<bool> get isScanning => _scanning.stream;

  @override
  Stream<List<ScanResult>> get scanResults => _results.stream;

  bool get hasScanResultsListener => _results.hasListener;

  bool get hasScanningListener => _scanning.hasListener;

  @override
  Future<void> startScan({
    required Duration timeout,
    required bool androidUsesFineLocation,
  }) async {
    startScanCalls++;
    lastTimeout = timeout;
    lastAndroidUsesFineLocation = androidUsesFineLocation;
    final error = startScanError;
    if (error != null) {
      startScanStarted.complete();
      throw error;
    }
    final completer = startScanCompleter;
    if (completer != null) {
      startScanStarted.complete();
      await completer.future;
    }
    _isScanningNow = true;
    _scanning.add(true);
    if (!startScanStarted.isCompleted) {
      startScanStarted.complete();
    }
  }

  @override
  Future<void> stopScan() async {
    stopScanCalls++;
    _isScanningNow = false;
    _scanning.add(false);
  }

  void emitResults(List<ScanResult> results) => _results.add(results);

  void emitError(Object error) => _results.addError(error);

  void emitScanning(bool value) {
    _isScanningNow = value;
    _scanning.add(value);
  }

  void emitAdapterState(BluetoothAdapterState value) =>
      _adapterStates.add(value);
}
