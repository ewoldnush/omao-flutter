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

  /// 连续写失败达到该次数才考虑降级，单次失败视为瞬时抖动。
  static const _maxConsecutiveWriteFailures = 3;

  /// 单个 GATT 读/订阅操作的超时，避免设备无响应时阻塞整条串行队列。
  static const _gattOperationTimeout = Duration(seconds: 3);

  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _writeCharacteristic;
  BluetoothCharacteristic? _notifyCharacteristic;

  final _connectionStateController =
      StreamController<BleConnectionState>.broadcast();
  final _deviceInfoController =
      StreamController<Map<String, dynamic>>.broadcast();

  StreamSubscription<BluetoothConnectionState>? _connectionSub;
  StreamSubscription<List<int>>? _notifySub;
  final List<StreamSubscription<List<int>>> _deviceInfoSubs =
      <StreamSubscription<List<int>>>[];

  /// Android GATT 同一时刻只允许一个操作在飞，服务发现/信息读取期间持有此锁，
  /// 发包帧遇到锁则直接丢弃（实时信号，补发无意义）。
  Future<void>? _gattExclusiveOp;
  bool _hasLoggedGattBusySkip = false;

  int _consecutiveWriteFailures = 0;
  bool _isRecoveringWrite = false;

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
      _consecutiveWriteFailures = 0;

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

    if (_gattExclusiveOp != null) {
      if (!_hasLoggedGattBusySkip) {
        _hasLoggedGattBusySkip = true;
        AppLogger().info(
          '$_tag: [BT-Sync] skip writePayload, gatt busy with exclusive op',
        );
      }
      return;
    }
    _hasLoggedGattBusySkip = false;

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
      _consecutiveWriteFailures = 0;
    } catch (e, stackTrace) {
      await _handleWriteFailure(e, stackTrace);
    }
  }

  /// 写失败不再等同于断连：先容忍瞬时抖动，达到阈值后以平台连接状态为准，
  /// 链路仍在则尝试刷新特征句柄，确认掉线才走断连流程。
  Future<void> _handleWriteFailure(Object error, StackTrace stackTrace) async {
    _consecutiveWriteFailures++;

    if (_consecutiveWriteFailures < _maxConsecutiveWriteFailures) {
      AppLogger().info(
        '$_tag: [BT-Sync] write failed '
        '($_consecutiveWriteFailures/$_maxConsecutiveWriteFailures), '
        'tolerated: $error',
      );
      return;
    }

    AppLogger().error(
      '$_tag: write failed $_consecutiveWriteFailures times consecutively',
      error: error,
      stackTrace: stackTrace,
    );

    if (!_isLinkAliveOnPlatform()) {
      AppLogger().warning(
        '$_tag: [BT-Sync] platform reports link down, treating as disconnected',
      );
      _onDisconnected();
      return;
    }

    if (_isRecoveringWrite) {
      return;
    }

    AppLogger().warning(
      '$_tag: [BT-Sync] link still alive, refreshing characteristics '
      'instead of disconnecting',
    );
    _isRecoveringWrite = true;
    _consecutiveWriteFailures = 0;
    try {
      final device = _connectedDevice;
      if (device != null) {
        await _discoverAndSetupServices(device);
      }
    } catch (e, st) {
      AppLogger().error(
        '$_tag: [BT-Sync] characteristic refresh failed, keeping link',
        error: e,
        stackTrace: st,
      );
    } finally {
      _isRecoveringWrite = false;
    }
  }

  /// 以平台连接状态为准判断链路是否还活着，而非仅凭一次写异常。
  bool _isLinkAliveOnPlatform() {
    final device = _connectedDevice;
    if (device == null) {
      return false;
    }
    return device.isConnected;
  }

  void dispose() {
    _connectionSub?.cancel();
    _notifySub?.cancel();
    unawaited(_cancelDeviceInfoSubs());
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

  /// 串行执行 GATT 操作，防止服务发现、特征读取与周期发包互相踩。
  Future<T> _runExclusiveGatt<T>(Future<T> Function() action) async {
    while (_gattExclusiveOp != null) {
      await _gattExclusiveOp;
    }

    final completer = Completer<void>();
    _gattExclusiveOp = completer.future;
    try {
      return await action();
    } finally {
      _gattExclusiveOp = null;
      completer.complete();
    }
  }

  Future<void> _discoverAndSetupServices(BluetoothDevice device) {
    return _runExclusiveGatt(() => _discoverAndSetupServicesLocked(device));
  }

  Future<void> _discoverAndSetupServicesLocked(BluetoothDevice device) async {
    await _cancelDeviceInfoSubs();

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
        await _notifySub?.cancel();
        _notifySub = null;
        await _notifyCharacteristic!.setNotifyValue(true).timeout(
          _gattOperationTimeout,
        );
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

    await _readDeviceInfo(services);
  }

  /// 逐个串行读取/订阅设备信息特征。并发发起会与服务发现、周期发包争抢
  /// 同一条 GATT 队列，导致间歇性失败。
  Future<void> _readDeviceInfo(List<BluetoothService> services) async {
    for (final service in services) {
      for (final char in service.characteristics) {
        final uuid = char.uuid.str128.toUpperCase();

        // Read serial number from Device Information Service
        if (_matchesUuid(
          uuid,
          BleDeviceProtocol.serialNumberCharacteristicUuid,
        )) {
          if (char.properties.read) {
            final value = await _safeRead(char);
            if (value != null && value.isNotEmpty) {
              _deviceSerialNumber = String.fromCharCodes(value).trim();
              AppLogger().info(
                '$_tag: device serial number: $_deviceSerialNumber',
              );
            }
          }
          continue;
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
            final value = await _safeRead(char);
            if (value != null) {
              _handleCharacteristicValue(uuid, value);
            }
          }
          if (char.properties.notify && await _safeSetNotify(char)) {
            _deviceInfoSubs.add(
              char.lastValueStream.listen((value) {
                _handleCharacteristicValue(uuid, value);
              }),
            );
          }
        }
      }
    }
  }

  Future<List<int>?> _safeRead(BluetoothCharacteristic char) async {
    try {
      return await char.read().timeout(_gattOperationTimeout);
    } catch (e) {
      AppLogger().warning('$_tag: read ${char.uuid.str} failed: $e');
      return null;
    }
  }

  Future<bool> _safeSetNotify(BluetoothCharacteristic char) async {
    try {
      await char.setNotifyValue(true).timeout(_gattOperationTimeout);
      return true;
    } catch (e) {
      AppLogger().warning('$_tag: setNotify ${char.uuid.str} failed: $e');
      return false;
    }
  }

  Future<void> _cancelDeviceInfoSubs() async {
    if (_deviceInfoSubs.isEmpty) {
      return;
    }
    final subs = List<StreamSubscription<List<int>>>.from(_deviceInfoSubs);
    _deviceInfoSubs.clear();
    for (final sub in subs) {
      await sub.cancel();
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
    _consecutiveWriteFailures = 0;
    _hasLoggedGattBusySkip = false;
    _connectionSub?.cancel();
    _connectionSub = null;
    _notifySub?.cancel();
    _notifySub = null;
    unawaited(_cancelDeviceInfoSubs());
    _connectionStateController.add(BleConnectionState.disconnected);
  }
}

@Riverpod(keepAlive: true)
BleConnectionManager bleConnectionManager(Ref ref) {
  final manager = BleConnectionManager();
  ref.onDispose(manager.dispose);
  return manager;
}
