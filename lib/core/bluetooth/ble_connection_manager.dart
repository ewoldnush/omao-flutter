import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../logging/app_logger.dart';
import 'ble_device_protocol.dart';
import 'models/ble_device.dart';

part 'ble_connection_manager.g.dart';

enum BleConnectionState { disconnected, connecting, connected, disconnecting }

class BleScanException implements Exception {
  const BleScanException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Manages BLE scanning, connection, and disconnection.
class BleConnectionManager {
  static const _tag = 'BleConnectionManager';

  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _writeCharacteristic;
  BluetoothCharacteristic? _notifyCharacteristic;

  final _connectionStateController =
      StreamController<BleConnectionState>.broadcast();
  final _deviceInfoController =
      StreamController<Map<String, dynamic>>.broadcast();

  StreamSubscription<BluetoothConnectionState>? _connectionSub;
  StreamSubscription<List<int>>? _notifySub;

  BleDevice? _currentDevice;
  BleDevice? _lastKnownDevice;
  String? _deviceSerialNumber;
  Map<String, dynamic> _lastDeviceInfo = <String, dynamic>{};

  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  /// 设备上报信息流（电池、档位等）
  Stream<Map<String, dynamic>> get deviceInfoStream =>
      _deviceInfoController.stream;

  BleDevice? get connectedDevice => _currentDevice;

  /// Last device that connected successfully; used to recover after Unity
  /// container switches that drop the GATT session.
  BleDevice? get lastKnownDevice => _lastKnownDevice;

  /// 已连接设备的序列号（如 DVS251NRWWST20250930001）
  String? get deviceSerialNumber => _deviceSerialNumber;

  bool get isConnected => _connectedDevice != null;

  Map<String, dynamic> get lastDeviceInfo =>
      Map<String, dynamic>.unmodifiable(_lastDeviceInfo);

  // /// 扫描附近的 OMAO 设备
  // Stream<List<BleDevice>> scanDevices({
  //   Duration timeout = const Duration(seconds: 10),
  // }) {
  //   final discoveredDevices = <String, BleDevice>{};
  //   final controller = StreamController<List<BleDevice>>();
  //
  //   FlutterBluePlus.startScan(
  //     timeout: timeout,
  //     androidUsesFineLocation: true,
  //   );
  //
  //   final scanSub = FlutterBluePlus.scanResults.listen((results) {
  //     for (final r in results) {
  //       if (!_isTargetDevice(r)) continue;
  //
  //       final deviceName = r.advertisementData.advName.isNotEmpty
  //           ? r.advertisementData.advName
  //           : r.device.platformName;
  //
  //       if (deviceName.isEmpty) continue;
  //
  //       discoveredDevices[r.device.remoteId.str] = BleDevice(
  //         id: r.device.remoteId.str,
  //         name: deviceName,
  //         rssi: r.rssi,
  //       );
  //       controller.add(discoveredDevices.values.toList());
  //     }
  //   });
  //
  //   FlutterBluePlus.isScanning.listen((scanning) {
  //     if (!scanning) {
  //       scanSub.cancel();
  //       controller.close();
  //     }
  //   });
  //
  //   return controller.stream;
  // }

  /// 扫描附近的 OMAO 设备,修复首次无法连接蓝牙
  Stream<List<BleDevice>> scanDevices({
    Duration timeout = const Duration(seconds: 10),
  }) async* {
    final discoveredDevices = <String, BleDevice>{};
    final controller = StreamController<List<BleDevice>>();
    StreamSubscription<List<ScanResult>>? scanSub;
    StreamSubscription<bool>? scanStateSub;

    Future<void> cancelSubscriptions() async {
      await scanSub?.cancel();
      await scanStateSub?.cancel();
      scanSub = null;
      scanStateSub = null;
    }

    Future<void> closeController() async {
      if (!controller.isClosed) {
        await controller.close();
      }
    }

    controller.onCancel = () async {
      await cancelSubscriptions();
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }
    };

    try {
      final isSupported = await FlutterBluePlus.isSupported;
      if (!isSupported) {
        throw const BleScanException('当前设备不支持蓝牙');
      }

      // iOS CoreBluetooth 冷启动时首个状态是 unknown，需等其过渡到确定状态
      final adapterState = await FlutterBluePlus.adapterState
          .where((s) => s != BluetoothAdapterState.unknown)
          .first
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => BluetoothAdapterState.off,
          );
      if (adapterState != BluetoothAdapterState.on) {
        throw const BleScanException('请先开启蓝牙');
      }

      await FlutterBluePlus.stopScan();

      scanSub = FlutterBluePlus.onScanResults.listen(
        (results) {
          for (final result in results) {
            if (!_isTargetDevice(result)) {
              continue;
            }

            final deviceName =
                result.advertisementData.advName.isNotEmpty
                    ? result.advertisementData.advName
                    : result.device.platformName;

            if (deviceName.isEmpty) {
              continue;
            }

            discoveredDevices[result.device.remoteId.str] = BleDevice(
              id: result.device.remoteId.str,
              name: deviceName,
              rssi: result.rssi,
            );
            controller.add(discoveredDevices.values.toList());
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          AppLogger().error(
            '$_tag: scan stream failed',
            error: error,
            stackTrace: stackTrace,
          );
          controller.addError(error, stackTrace);
          unawaited(closeController());
        },
      );

      var hasStartedScanning = false;
      scanStateSub = FlutterBluePlus.isScanning.listen((scanning) {
        if (scanning) {
          hasStartedScanning = true;
          return;
        }

        if (!hasStartedScanning) {
          return;
        }

        unawaited(cancelSubscriptions());
        unawaited(closeController());
      });

      await FlutterBluePlus.startScan(
        timeout: timeout,
        androidUsesFineLocation: true,
      );
    } catch (error, stackTrace) {
      AppLogger().error(
        '$_tag: start scan failed',
        error: error,
        stackTrace: stackTrace,
      );
      controller.addError(error, stackTrace);
      await cancelSubscriptions();
      await closeController();
    }

    try {
      yield* controller.stream;
    } finally {
      await cancelSubscriptions();
    }
  }

  /// 停止扫描
  Future<void> stopScan() async {
    await FlutterBluePlus.stopScan();
  }

  /// 连接指定设备
  Future<void> connect(BleDevice device) async {
    _connectionStateController.add(BleConnectionState.connecting);
    AppLogger().info('$_tag: connecting to ${device.name} (${device.id})');

    try {
      final btDevice = BluetoothDevice.fromId(device.id);

      await btDevice.connect(
        autoConnect: false,
        timeout: const Duration(seconds: 15),
      );

      _connectedDevice = btDevice;
      _currentDevice = device.copyWith(isConnected: true);
      _lastKnownDevice = device;
      _lastDeviceInfo = {'deviceName': device.name};

      _connectionSub = btDevice.connectionState.listen((state) {
        AppLogger().info(
          '$_tag: [BT-Sync] platform connectionState=$state '
          'device=${device.name} ts=${DateTime.now().toIso8601String()}',
        );
        if (state == BluetoothConnectionState.disconnected) {
          _onDisconnected();
        }
      });

      await _discoverAndSetupServices(btDevice);

      _connectionStateController.add(BleConnectionState.connected);
      AppLogger().info(
        '$_tag: [BT-Sync] connected to ${device.name} '
        'write=${_writeCharacteristic != null} notify=${_notifyCharacteristic != null} '
        'ts=${DateTime.now().toIso8601String()}',
      );
    } catch (e) {
      AppLogger().error('$_tag: connection failed', error: e);
      _connectedDevice = null;
      _currentDevice = null;
      _lastDeviceInfo = <String, dynamic>{};
      _connectionStateController.add(BleConnectionState.disconnected);
      rethrow;
    }
  }

  /// Ensures GATT is ready to accept signal writes. Re-discovers services when
  /// the link looks connected but characteristics were cleared, or reconnects
  /// the last known device after an implicit disconnect.
  Future<bool> ensureReadyForSignals() async {
    if (isConnected) {
      if (_writeCharacteristic != null) {
        return true;
      }

      AppLogger().info(
        '$_tag: [BT-Sync] ensureReadyForSignals rediscover services '
        'device=${_currentDevice?.name}',
      );
      try {
        await _discoverAndSetupServices(_connectedDevice!);
        if (_writeCharacteristic != null) {
          _connectionStateController.add(BleConnectionState.connected);
          return true;
        }
      } catch (error, stackTrace) {
        AppLogger().error(
          '$_tag: [BT-Sync] service rediscovery failed: $error',
          error: error,
          stackTrace: stackTrace,
        );
      }
      _onDisconnected();
    }

    final device = _lastKnownDevice;
    if (device == null) {
      AppLogger().info('$_tag: [BT-Sync] ensureReadyForSignals no last device');
      return false;
    }

    AppLogger().info(
      '$_tag: [BT-Sync] ensureReadyForSignals reconnect ${device.name}',
    );
    try {
      await connect(device);
      return _writeCharacteristic != null;
    } catch (error, stackTrace) {
      AppLogger().error(
        '$_tag: [BT-Sync] ensureReadyForSignals reconnect failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  /// 断开当前连接
  Future<void> disconnect() async {
    if (_connectedDevice == null) return;
    _connectionStateController.add(BleConnectionState.disconnecting);
    AppLogger().info('$_tag: disconnecting');

    try {
      await _notifySub?.cancel();
      _notifySub = null;
      await _connectedDevice?.disconnect();
    } catch (e) {
      AppLogger().error('$_tag: disconnect error', error: e);
    } finally {
      _onDisconnected();
    }
  }

  /// 写入原始蓝牙负载
  Future<void> writePayload(Uint8List payload) async {
    if (_connectedDevice == null || _writeCharacteristic == null) {
      AppLogger().info(
        '$_tag: [BT-Sync] skip writePayload '
        'connected=${_connectedDevice != null} '
        'hasWrite=${_writeCharacteristic != null} '
        'payloadLen=${payload.length}',
      );
      return;
    }

    try {
      final writeCharacteristic = _writeCharacteristic!;
      final withoutResponse =
          writeCharacteristic.properties.writeWithoutResponse;
      // AppLogger().debug(
      //   '$_tag: write payload=${payload.toList()} '
      //   'char=${writeCharacteristic.uuid.str} '
      //   'withoutResponse=$withoutResponse '
      //   'write=${writeCharacteristic.properties.write} '
      //   'writeWithoutResponse=${writeCharacteristic.properties.writeWithoutResponse}',
      // );
      await writeCharacteristic.write(
        payload.toList(),
        withoutResponse: withoutResponse,
      );
    } catch (e, stackTrace) {
      AppLogger().error(
        '$_tag: write failed',
        error: e,
        stackTrace: stackTrace,
      );
      _onDisconnected();
    }
  }

  void dispose() {
    _connectionSub?.cancel();
    _notifySub?.cancel();
    _connectedDevice?.disconnect();
    _connectionStateController.close();
    _deviceInfoController.close();
  }

  bool _isTargetDevice(ScanResult result) {
    final name =
        result.advertisementData.advName.isNotEmpty
            ? result.advertisementData.advName
            : result.device.platformName;

    if (name.isEmpty) return false;

    final trimmedName = name.trim();
    final nameMatch = BleDeviceProtocol.targetNamePrefixes.any(
      (prefix) => trimmedName.startsWith(prefix),
    );

    if (!nameMatch) return false;

    final mfgData = result.advertisementData.manufacturerData;
    if (mfgData.isNotEmpty) {
      final hasTargetMfg = mfgData.containsKey(
        BleDeviceProtocol.targetManufacturerId,
      );
      if (hasTargetMfg) return true;
    }

    return nameMatch;
  }

  Future<void> _discoverAndSetupServices(BluetoothDevice device) async {
    final services = await device.discoverServices();
    _writeCharacteristic = null;
    _notifyCharacteristic = null;

    for (final service in services) {
      final serviceUuid = service.uuid.str128.toUpperCase();
      final isTargetService = _matchesUuid(
        serviceUuid,
        BleDeviceProtocol.serviceUuid,
      );

      for (final char in service.characteristics) {
        final uuid = char.uuid.str128.toUpperCase();

        if (isTargetService) {
          if (_matchesUuid(uuid, BleDeviceProtocol.writeCharacteristicUuid)) {
            _writeCharacteristic = char;
          }
          if (_matchesUuid(uuid, BleDeviceProtocol.notifyCharacteristicUuid)) {
            _notifyCharacteristic = char;
          }
        }
      }
    }

    AppLogger().info(
      '$_tag: service discovery '
      'write=${_writeCharacteristic != null} '
      'notify=${_notifyCharacteristic != null}',
    );

    if (_notifyCharacteristic != null) {
      try {
        await _notifyCharacteristic!.setNotifyValue(true);
        _notifySub = _notifyCharacteristic!.lastValueStream.listen(
          _onCharacteristicNotified,
        );
      } catch (e, stackTrace) {
        AppLogger().warning(
          '$_tag: notify setup failed, continue without notify',
        );
        AppLogger().error(
          '$_tag: notify setup failed',
          error: e,
          stackTrace: stackTrace,
        );
        _notifyCharacteristic = null;
      }
    }

    _readDeviceInfo(services);
  }

  void _readDeviceInfo(List<BluetoothService> services) {
    for (final service in services) {
      for (final char in service.characteristics) {
        final uuid = char.uuid.str128.toUpperCase();

        // Read serial number from Device Information Service
        if (_matchesUuid(
          uuid,
          BleDeviceProtocol.serialNumberCharacteristicUuid,
        )) {
          if (char.properties.read) {
            char
                .read()
                .then((value) {
                  if (value.isNotEmpty) {
                    _deviceSerialNumber = String.fromCharCodes(value).trim();
                    AppLogger().info(
                      '$_tag: device serial number: $_deviceSerialNumber',
                    );
                  }
                })
                .catchError((_) {});
          }
        }

        if (_matchesUuid(uuid, BleDeviceProtocol.batteryCharacteristicUuid) ||
            _matchesUuid(
              uuid,
              BleDeviceProtocol.deviceNameCharacteristicUuid,
            ) ||
            _matchesUuid(
              uuid,
              BleDeviceProtocol.vibrationTypeCharacteristicUuid,
            ) ||
            _matchesUuid(
              uuid,
              BleDeviceProtocol.remainingTimeCharacteristicUuid,
            ) ||
            _matchesUuid(
              uuid,
              BleDeviceProtocol.controlSourceCharacteristicUuid,
            )) {
          if (char.properties.read) {
            char
                .read()
                .then((value) {
                  _handleCharacteristicValue(uuid, value);
                })
                .catchError((_) {});
          }
          if (char.properties.notify) {
            char
                .setNotifyValue(true)
                .then((_) {
                  char.lastValueStream.listen((value) {
                    _handleCharacteristicValue(uuid, value);
                  });
                })
                .catchError((_) {});
          }
        }
      }
    }
  }

  bool _matchesUuid(String actualUuid, String expectedUuid) {
    return actualUuid.toUpperCase() == expectedUuid.toUpperCase();
  }

  void _handleCharacteristicValue(String uuid, List<int> value) {
    if (value.isEmpty) return;

    final info = <String, dynamic>{};

    if (uuid.startsWith('00002A19')) {
      info['batteryLevel'] = value[0] & 0xFF;
    } else if (uuid.startsWith('00002A00')) {
      info['deviceName'] = String.fromCharCodes(value);
    } else if (uuid.startsWith('0000F220')) {
      info['currentGear'] = value;
    } else if (uuid.startsWith('0000F221')) {
      info['vibrationType'] = value[0] & 0xFF;
    } else if (uuid.startsWith('0000F241')) {
      info['remainingTime'] = value[0] & 0xFF;
    } else if (uuid.startsWith('0000F260')) {
      info['controlSource'] = value[0] & 0xFF;
    }

    if (info.isNotEmpty) {
      _lastDeviceInfo = {..._lastDeviceInfo, ...info};
      _deviceInfoController.add(Map<String, dynamic>.from(_lastDeviceInfo));
    }
  }

  void _onCharacteristicNotified(List<int> value) {
    _handleCharacteristicValue(
      BleDeviceProtocol.notifyCharacteristicUuid.toUpperCase(),
      value,
    );
  }

  void _onDisconnected() {
    AppLogger().info(
      '$_tag: [BT-Sync] disconnected '
      'hadDevice=${_connectedDevice != null} '
      'ts=${DateTime.now().toIso8601String()}',
    );
    _connectedDevice = null;
    _writeCharacteristic = null;
    _notifyCharacteristic = null;
    _deviceSerialNumber = null;
    _currentDevice = _currentDevice?.copyWith(isConnected: false);
    _connectionSub?.cancel();
    _connectionSub = null;
    _notifySub?.cancel();
    _notifySub = null;
    _connectionStateController.add(BleConnectionState.disconnected);
  }
}

@Riverpod(keepAlive: true)
BleConnectionManager bleConnectionManager(Ref ref) {
  final manager = BleConnectionManager();
  ref.onDispose(manager.dispose);
  return manager;
}
