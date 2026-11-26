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
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';

void main() {
  test('controller.connection-contracts.keep-ble-out-of-feature-read-models', () {
    final flowSource = File(
      'lib/features/controller/application/providers/controller_connection_flow.dart',
    ).readAsStringSync();
    final usageSource = File(
      'lib/features/controller/application/services/waveform_usage_log_service.dart',
    ).readAsStringSync();

    expect(flowSource.contains('managedConnections'), isFalse);
    expect(usageSource.contains('BleConnectionManager'), isFalse);
    expect(usageSource.contains('BleManagedConnection'), isFalse);
  });

  test(
    'controller.architecture.device-boundary.rejects-ble-compatibility-dependencies',
    () {
      const featureRoots = <String>[
        'lib/features/controller/application',
        'lib/features/controller/presentation',
        'lib/features/resonance/application',
        'lib/features/resonance/presentation',
        'lib/features/story/application',
        'lib/features/story/presentation',
      ];
      const prohibitedReferences = <String>[
        'BleManagedConnection',
        'BleOutputLease',
        'BleSignalArbitrator',
        'bleConnectionRegistryProvider',
        'bleConnectionManagerProvider',
        'core/bluetooth/ble_session_participant.dart',
        'core/bluetooth/profiles/',
        'ble_device_output_encoder.dart',
      ];

      for (final root in featureRoots) {
        for (final entity in Directory(root).listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final source = entity.readAsStringSync();
          for (final prohibited in prohibitedReferences) {
            expect(
              source.contains(prohibited),
              isFalse,
              reason:
                  '${entity.path} must consume Device context/control/output '
                  'contracts instead of $prohibited.',
            );
          }
        }
      }
    },
  );

  test('controller.binding.compatibility-entry.remains-removed', () {
    const controllerProviderFiles = <String>[
      'lib/features/controller/application/providers/controller_providers.dart',
      'lib/features/controller/application/providers/controller_providers.g.dart',
    ];

    for (final sourceFile in controllerProviderFiles) {
      final source = File(sourceFile).readAsStringSync();
      expect(source.contains('deviceBindingsProvider'), isFalse);
      expect(source.contains('activeDeviceBindingProvider'), isFalse);
      expect(source.contains('getActiveDeviceBindings'), isFalse);
      expect(source.contains('getActiveDeviceBinding'), isFalse);
    }
  });

  test('device.connection-contracts.keep-managed-handles-internal', () {
    const publicConnectionFiles = <String>[
      'lib/features/device/application/connection/device_connection_store.dart',
      'lib/features/device/application/providers/connected_omao_product_connections_provider.dart',
    ];

    for (final sourceFile in publicConnectionFiles) {
      final source = File(sourceFile).readAsStringSync();
      expect(
        source.contains('final BleManagedConnection managedConnection'),
        isFalse,
        reason: '$sourceFile must publish scalar Device facts only.',
      );
      expect(
        source.contains('List<BleManagedConnection> get managedConnections'),
        isFalse,
        reason: '$sourceFile must not reopen the raw connection collection.',
      );
    }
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

    final catalog = _RuntimeCatalog(store);
    final one = global.productView(OmaoProductId.omaoOne, catalog);
    final mio = global.productView(OmaoProductId.omaoMio, catalog);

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
        _RuntimeCatalog(store),
      );

      expect(view.hasConflictingDevices, isTrue);
      expect(view.isConnected, isFalse);
      expect(view.productLogicalDeviceId, isNull);
    },
  );
}

class _RuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  _RuntimeCatalog(DeviceConnectionStoreState state)
    : devices = state.devicesByLogicalDeviceId.values
          .map(DeviceRuntimeSnapshot.fromConnectionView)
          .toList();

  @override
  final List<DeviceRuntimeSnapshot> devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices =>
      devices.where((device) => device.isOutputAvailable).toList();

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) {
    for (final device in devices) {
      if (device.logicalDeviceId == logicalDeviceId) return device;
    }
    return null;
  }

  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) {
    final runtime = deviceOf(logicalDeviceId);
    return runtime == null
        ? const DeviceConnectionUnavailable(
            reason: DeviceConnectionUnavailableReason.unknown,
            connectionSessionId: null,
          )
        : DeviceConnectionAvailable(runtime);
  }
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
