import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

void main() {
  test('controller.connection.product-view.hides-other-connected-product', () {
    const global = ControllerConnectionFlowState(
      deviceName: 'OMAO-ONE 测试设备',
      batteryLevel: 80,
      connectionStatus: DeviceConnectionStatus.connected,
      connectedProduct: OmaoProductId.omaoOne,
    );

    final one = global.forProduct(OmaoProductId.omaoOne);
    final mio = global.forProduct(OmaoProductId.omaoMio);

    expect(one.isConnected, isTrue);
    expect(one.deviceName, 'OMAO-ONE 测试设备');
    expect(mio.connectionStatus, DeviceConnectionStatus.disconnected);
    expect(mio.deviceName, 'OMAO');
    expect(mio.batteryLevel, 0);
  });

  test('controller.connection.product-view.exposes-only-own-operation', () {
    const global = ControllerConnectionFlowState(
      connectionStatus: DeviceConnectionStatus.connecting,
      isSearching: true,
      operationProduct: OmaoProductId.omaoMio,
    );

    final one = global.forProduct(OmaoProductId.omaoOne);
    final mio = global.forProduct(OmaoProductId.omaoMio);

    expect(one.connectionStatus, DeviceConnectionStatus.disconnected);
    expect(one.isSearching, isFalse);
    expect(mio.connectionStatus, DeviceConnectionStatus.connecting);
    expect(mio.isSearching, isTrue);
  });
}
