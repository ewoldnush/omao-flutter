import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ble_platform_adapter.dart';
import 'ble_platform_device_identity.dart';

class BleScannerException implements Exception {
  const BleScannerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Parameters for one [BleScanner] scan task.
class BleScanRequest {
  const BleScanRequest({
    this.timeout = const Duration(seconds: 10),
    this.androidUsesFineLocation = true,
  });

  final Duration timeout;
  final bool androidUsesFineLocation;
}

/// Immutable BLE advertisement facts observed during a scan.
///
/// This is deliberately protocol-agnostic. Product/model filtering belongs to
/// a discovery service built on top of the scanner.
class BleScanAdvertisement {
  BleScanAdvertisement({
    required this.deviceId,
    required this.name,
    required this.rssi,
    Map<int, List<int>> manufacturerData = const <int, List<int>>{},
    Iterable<String> serviceUuids = const <String>[],
    Map<String, List<int>> serviceData = const <String, List<int>>{},
  }) : manufacturerData = Map<int, List<int>>.unmodifiable(<int, List<int>>{
         for (final entry in manufacturerData.entries)
           entry.key: List<int>.unmodifiable(entry.value),
       }),
       serviceUuids = List<String>.unmodifiable(serviceUuids),
       serviceData = Map<String, List<int>>.unmodifiable(<String, List<int>>{
         for (final entry in serviceData.entries)
           entry.key: List<int>.unmodifiable(entry.value),
       });

  final String deviceId;
  final String name;
  final int rssi;
  final Map<int, List<int>> manufacturerData;
  final List<String> serviceUuids;
  final Map<String, List<int>> serviceData;

  /// Chooses the advertised name when present, otherwise the platform name.
  static String resolveName({
    required String advertisedName,
    required String platformName,
  }) => advertisedName.isNotEmpty ? advertisedName : platformName;
}

abstract interface class BleScanSource {
  Stream<BleScanAdvertisement> scan(BleScanRequest request);
  Future<void> stop();
}

/// Owns one platform BLE scan and emits raw, protocol-independent facts.
///
/// A platform adapter can support only one active scan. Calling [scan] while
/// a scan is active reports an error; callers must first call [stop] or share
/// the existing scan stream at a higher layer.
class BleScanner implements BleScanSource {
  BleScanner({BlePlatformAdapter? platform})
    : _platform = platform ?? const FlutterBluePlusPlatformAdapter();

  final BlePlatformAdapter _platform;
  Future<void> Function()? _stopActiveScan;

  bool get isScanning => _platform.isScanningNow;

  @override
  Stream<BleScanAdvertisement> scan(BleScanRequest request) async* {
    if (_stopActiveScan != null || _platform.isScanningNow) {
      throw StateError('A BLE scan is already active');
    }

    final controller = StreamController<BleScanAdvertisement>();
    StreamSubscription<List<ScanResult>>? scanSubscription;
    StreamSubscription<bool>? scanStateSubscription;
    var hasStartedScanning = false;
    Future<void>? termination;

    Future<void> cancelSubscriptions({bool cancelScanState = true}) async {
      await scanSubscription?.cancel();
      if (cancelScanState) {
        await scanStateSubscription?.cancel();
      }
      scanSubscription = null;
      if (cancelScanState) {
        scanStateSubscription = null;
      }
    }

    Future<void> closeController() async {
      if (!controller.isClosed) {
        final closeFuture = controller.close();
        // Before the async generator reaches yield*, failures such as a
        // disabled adapter occur without a stream listener. Awaiting close in
        // that state deadlocks because close waits for the first listener.
        if (controller.hasListener) {
          await closeFuture;
        }
      }
    }

    Future<void> terminate({
      required bool stopPlatform,
      bool cancelScanState = true,
    }) {
      return termination ??= () async {
        await cancelSubscriptions(cancelScanState: cancelScanState);
        if (stopPlatform) {
          await _platform.stopScan();
        }
        await closeController();
      }();
    }

    _stopActiveScan = () => terminate(stopPlatform: true);
    controller.onCancel = () async {
      if (termination != null) {
        return;
      }
      await terminate(stopPlatform: true);
    };

    try {
      if (!await _platform.isSupported) {
        throw const BleScannerException('当前设备不支持蓝牙');
      }

      final adapterState = await _platform.adapterState
          .where((state) => state != BluetoothAdapterState.unknown)
          .first
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => BluetoothAdapterState.off,
          );
      if (adapterState != BluetoothAdapterState.on) {
        throw const BleScannerException('请先开启蓝牙');
      }

      scanSubscription = _platform.scanResults.listen(
        (results) {
          for (final result in results) {
            controller.add(_advertisementFrom(result));
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          controller.addError(error, stackTrace);
          unawaited(() async {
            await terminate(stopPlatform: true);
          }());
        },
      );
      scanStateSubscription = _platform.isScanning.listen((scanning) {
        if (scanning) {
          hasStartedScanning = true;
          return;
        }
        if (hasStartedScanning) {
          unawaited(terminate(stopPlatform: false, cancelScanState: false));
        }
      });

      await _platform.startScan(
        timeout: request.timeout,
        androidUsesFineLocation: request.androidUsesFineLocation,
      );
    } catch (error, stackTrace) {
      controller.addError(error, stackTrace);
      await terminate(stopPlatform: false);
    }

    try {
      yield* controller.stream;
    } finally {
      await cancelSubscriptions();
      _stopActiveScan = null;
    }
  }

  @override
  Future<void> stop() async {
    final stopActiveScan = _stopActiveScan;
    if (stopActiveScan != null) {
      await stopActiveScan();
      return;
    }
    await _platform.stopScan();
  }

  BleScanAdvertisement _advertisementFrom(ScanResult result) {
    final advertisementData = result.advertisementData;
    final identity = BlePlatformDeviceIdentity.fromPlatformId(
      result.device.remoteId.str,
    );
    final name = BleScanAdvertisement.resolveName(
      advertisedName: advertisementData.advName,
      platformName: result.device.platformName,
    );
    return BleScanAdvertisement(
      // Android remote IDs are MAC addresses. On iOS FlutterBluePlus provides
      // the CoreBluetooth system identifier; adapters that expose a broadcast
      // MAC retain it as a MAC-shaped value.
      deviceId: identity.value,
      name: name,
      rssi: result.rssi,
      manufacturerData: advertisementData.manufacturerData,
      serviceUuids: advertisementData.serviceUuids.map((uuid) => uuid.str128),
      serviceData: <String, List<int>>{
        for (final entry in advertisementData.serviceData.entries)
          entry.key.str128: entry.value,
      },
    );
  }
}
