import 'dart:async';
import 'dart:typed_data';

import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';

/// 不访问系统蓝牙的 Patrol BLE 替身。
///
/// 仅替换蓝牙硬件边界：控制器页面、绑定记录、波形仓库和状态流仍使用真实实现。
/// [connected] 用于覆盖已连接与未连接两类页面状态；测试可读取 [writes] 断言
/// 页面确实向 BLE 边界发出了控制指令。
class PatrolBleConnectionManager extends BleConnectionManager {
  PatrolBleConnectionManager({
    bool connected = false,
    String deviceId = 'patrol-controller-device',
    String deviceName = 'OMAO Patrol 测试设备',
  }) : _isConnected = connected,
       _connectionState =
           connected
               ? BleConnectionState.ready
               : BleConnectionState.disconnected,
       _device = BleDevice(
         id: deviceId,
         name: deviceName,
         rssi: -42,
         isConnected: connected,
       );

  final BleDevice _device;
  final List<Uint8List> writes = [];
  final _connectionStates = StreamController<BleConnectionState>.broadcast();
  final _deviceInfos = StreamController<Map<String, dynamic>>.broadcast();
  bool _isConnected;
  BleConnectionState _connectionState;

  /// 当前模拟连接状态；发射状态事件后同步更新。
  bool get connected => _isConnected;

  @override
  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStates.stream;

  @override
  BleConnectionState get connectionState => _connectionState;

  @override
  Stream<Map<String, dynamic>> get deviceInfoStream => _deviceInfos.stream;

  @override
  BleDevice? get connectedDevice => _isConnected ? _device : null;

  @override
  bool get isConnected => _isConnected;

  @override
  Map<String, dynamic> get lastDeviceInfo => {
    'deviceName': _device.name,
    'batteryLevel': 86,
  };

  @override
  Future<void> stopScan() async {}

  @override
  Future<bool> ensureReadyForSignals() async => _isConnected;

  @override
  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async {
    if (!_isConnected) return false;
    writes.add(payload);
    return true;
  }

  @override
  Future<void> disconnect() async {
    emitConnectionState(BleConnectionState.disconnected);
  }

  /// 主动推送底层 BLE 状态，供断连、恢复和异常等 Patrol 场景复用。
  ///
  /// 这只模拟硬件事件；监听者（连接 flow、全局提示、控制状态）仍走生产代码。
  void emitConnectionState(BleConnectionState state) {
    _connectionState = state;
    _isConnected = state == BleConnectionState.ready;
    _connectionStates.add(state);
  }

  @override
  void dispose() {
    _connectionStates.close();
    _deviceInfos.close();
    super.dispose();
  }
}
