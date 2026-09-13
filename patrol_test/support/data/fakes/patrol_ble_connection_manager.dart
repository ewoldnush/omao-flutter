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
    this.connected = false,
    String deviceId = 'patrol-controller-device',
    String deviceName = 'OMAO Patrol 测试设备',
  }) : _device = BleDevice(
         id: deviceId,
         name: deviceName,
         rssi: -42,
         isConnected: connected,
       );

  final bool connected;
  final BleDevice _device;
  final List<Uint8List> writes = [];
  final _connectionStates = StreamController<BleConnectionState>.broadcast();
  final _deviceInfos = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStates.stream;

  @override
  BleConnectionState get connectionState =>
      connected ? BleConnectionState.ready : BleConnectionState.disconnected;

  @override
  Stream<Map<String, dynamic>> get deviceInfoStream => _deviceInfos.stream;

  @override
  BleDevice? get connectedDevice => connected ? _device : null;

  @override
  bool get isConnected => connected;

  @override
  Map<String, dynamic> get lastDeviceInfo => {
    'deviceName': _device.name,
    'batteryLevel': 86,
  };

  @override
  Future<void> stopScan() async {}

  @override
  Future<bool> ensureReadyForSignals() async => connected;

  @override
  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async {
    if (!connected) return false;
    writes.add(payload);
    return true;
  }

  @override
  Future<void> disconnect() async {
    _connectionStates.add(BleConnectionState.disconnected);
  }

  @override
  void dispose() {
    _connectionStates.close();
    _deviceInfos.close();
    super.dispose();
  }
}
