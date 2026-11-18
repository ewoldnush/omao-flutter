import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';

void main() {
  test('controller.connection-contracts.keep-ble-out-of-feature-read-models', () {
    final flowSource =
        File(
          'lib/features/controller/application/providers/controller_connection_flow.dart',
        ).readAsStringSync();
    final usageSource =
        File(
          'lib/features/controller/application/services/waveform_usage_log_service.dart',
        ).readAsStringSync();

    expect(flowSource.contains('managedConnections'), isFalse);
    expect(usageSource.contains('BleConnectionManager'), isFalse);
    expect(usageSource.contains('BleManagedConnection'), isFalse);
  });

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

  test('controller.connection.product-view.keeps-products-independent', () {
    final oneConnection = _connection(
      logicalDeviceId: 'one-a',
      profileId: OmaoOneBleProfileConfiguration.profileId,
      displayName: 'ONE-A',
      batteryLevel: 81,
    );
    final mioConnection = _connection(
      logicalDeviceId: 'mio-a',
      profileId: OmaoMioBleProfileConfiguration.profileId,
      displayName: 'MIO-A',
      batteryLevel: 62,
    );
    const global = ControllerConnectionFlowState(
      selectedLogicalDeviceId: 'mio-a',
    );
    final store = DeviceConnectionStoreState(
      devicesByLogicalDeviceId: <String, DeviceConnectionViewState>{
        oneConnection.logicalDeviceId:
            DeviceConnectionViewState.fromManagedConnection(oneConnection),
        mioConnection.logicalDeviceId:
            DeviceConnectionViewState.fromManagedConnection(mioConnection),
      },
      selectedLogicalDeviceId: 'mio-a',
    );

    final one = global.productView(OmaoProductId.omaoOne, store);
    final mio = global.productView(OmaoProductId.omaoMio, store);

    expect(one.isConnected, isTrue);
    expect(one.deviceName, 'ONE-A');
    expect(one.isSelectedControlTarget, isFalse);
    expect(mio.isConnected, isTrue);
    expect(mio.deviceName, 'MIO-A');
    expect(mio.isSelectedControlTarget, isTrue);
  });

  test(
    'controller.connection.product-view.blocks-conflicting-product-devices',
    () {
      final oneA = _connection(
        logicalDeviceId: 'one-a',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'ONE-A',
        batteryLevel: 81,
      );
      final oneB = _connection(
        logicalDeviceId: 'one-b',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'ONE-B',
        batteryLevel: 62,
      );
      final store = DeviceConnectionStoreState(
        devicesByLogicalDeviceId: <String, DeviceConnectionViewState>{
          oneA.logicalDeviceId: DeviceConnectionViewState.fromManagedConnection(
            oneA,
          ),
          oneB.logicalDeviceId: DeviceConnectionViewState.fromManagedConnection(
            oneB,
          ),
        },
      );

      final view = const ControllerConnectionFlowState().productView(
        OmaoProductId.omaoOne,
        store,
      );

      expect(view.hasConflictingDevices, isTrue);
      expect(view.isConnected, isFalse);
      expect(view.productLogicalDeviceId, isNull);
    },
  );
}

BleManagedConnection _connection({
  required String logicalDeviceId,
  required String profileId,
  required String displayName,
  required int batteryLevel,
}) => BleManagedConnection(
  logicalDeviceId: logicalDeviceId,
  platformDeviceId: 'platform-$logicalDeviceId',
  identityType: BleLogicalDeviceIdentityType.platformDeviceId,
  connectionSessionId: 1,
  state: BleConnectionState.ready,
  displayName: displayName,
  isOutputAvailable: true,
  deviceInfo: <String, dynamic>{
    'deviceName': displayName,
    'batteryLevel': batteryLevel,
  },
  serialNumber: null,
  connectionRecord: BleConnectionRecordContext(
    profileId: profileId,
    connectionSessionId: 1,
    connectedAt: DateTime(2026),
  ),
);
