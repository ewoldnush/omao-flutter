import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../domain/models/device_connection_state.dart';

/// Adapts BLE lifecycle facts at the Device boundary.
DeviceConnectionState deviceConnectionStateFromBle(BleConnectionState state) =>
    switch (state) {
      BleConnectionState.connecting ||
      BleConnectionState.discovering => DeviceConnectionState.connecting,
      BleConnectionState.ready => DeviceConnectionState.ready,
      BleConnectionState.reconnecting => DeviceConnectionState.reconnecting,
      BleConnectionState.disconnecting => DeviceConnectionState.disconnecting,
      BleConnectionState.disconnected ||
      BleConnectionState.degraded => DeviceConnectionState.offline,
    };
