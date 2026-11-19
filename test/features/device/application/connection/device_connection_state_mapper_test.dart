import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/features/device/application/connection/device_connection_state_mapper.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  test('device.connection-state.projects-ble-lifecycle', () {
    expect(
      deviceConnectionStateFromBle(BleConnectionState.disconnected),
      DeviceConnectionState.offline,
    );
    expect(
      deviceConnectionStateFromBle(BleConnectionState.degraded),
      DeviceConnectionState.offline,
    );
    expect(
      deviceConnectionStateFromBle(BleConnectionState.connecting),
      DeviceConnectionState.connecting,
    );
    expect(
      deviceConnectionStateFromBle(BleConnectionState.discovering),
      DeviceConnectionState.connecting,
    );
    expect(
      deviceConnectionStateFromBle(BleConnectionState.ready),
      DeviceConnectionState.ready,
    );
    expect(
      deviceConnectionStateFromBle(BleConnectionState.reconnecting),
      DeviceConnectionState.reconnecting,
    );
    expect(
      deviceConnectionStateFromBle(BleConnectionState.disconnecting),
      DeviceConnectionState.disconnecting,
    );
  });
}
