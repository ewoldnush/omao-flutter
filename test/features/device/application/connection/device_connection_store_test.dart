import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';

void main() {
  test('device.connection-store.projects-multi-product-state', () async {
    final registry = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: <Override>[
        bleConnectionRegistryProvider.overrideWithValue(registry),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });

    container.read(deviceConnectionStoreProvider);
    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'one-a',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'OMAO-ONE A',
        batteryLevel: 80,
      ),
      _connection(
        logicalDeviceId: 'mio-a',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        displayName: 'OMAO-MIO A',
        batteryLevel: 56,
      ),
    ]);
    await _flush();

    var state = container.read(deviceConnectionStoreProvider);
    expect(state.devicesByLogicalDeviceId.keys, containsAll(<String>['one-a', 'mio-a']));
    expect(
      state.activeDeviceForProduct(OmaoProductId.omaoOne)?.displayName,
      'OMAO-ONE A',
    );
    expect(
      state.activeDeviceForProduct(OmaoProductId.omaoMio)?.batteryLevel,
      56,
    );

    container
        .read(deviceConnectionStoreProvider.notifier)
        .selectCurrent('mio-a');
    state = container.read(deviceConnectionStoreProvider);
    expect(state.selectedLogicalDeviceId, 'mio-a');

    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'one-a',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'OMAO-ONE A',
        batteryLevel: 79,
      ),
    ]);
    await _flush();

    state = container.read(deviceConnectionStoreProvider);
    expect(state.deviceOf('one-a')?.batteryLevel, 79);
    expect(state.deviceOf('mio-a'), isNull);
    expect(state.selectedLogicalDeviceId, isNull);
  });

  test('device.connection-store.rejects-unknown-target-without-fallback', () async {
    final registry = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: <Override>[
        bleConnectionRegistryProvider.overrideWithValue(registry),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });

    container.read(deviceConnectionStoreProvider);
    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'one-a',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'OMAO-ONE A',
        batteryLevel: 80,
      ),
    ]);
    await _flush();

    container
        .read(deviceConnectionStoreProvider.notifier)
        .selectCurrent('unknown-device');

    final state = container.read(deviceConnectionStoreProvider);
    expect(state.selectedLogicalDeviceId, isNull);
    expect(state.selectedDevice, isNull);
    expect(state.hasReadyDeviceForProduct(OmaoProductId.omaoOne), isTrue);
  });

  test('device.connection-store.blocks-conflicting-product-devices', () async {
    final registry = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: <Override>[
        bleConnectionRegistryProvider.overrideWithValue(registry),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });

    container.read(deviceConnectionStoreProvider);
    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'one-a',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'OMAO-ONE A',
        batteryLevel: 80,
      ),
      _connection(
        logicalDeviceId: 'one-b',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'OMAO-ONE B',
        batteryLevel: 60,
      ),
    ]);
    await _flush();

    final state = container.read(deviceConnectionStoreProvider);
    expect(state.hasConflictingDevicesForProduct(OmaoProductId.omaoOne), isTrue);
    expect(state.activeDeviceForProduct(OmaoProductId.omaoOne), isNull);
    expect(state.hasReadyDeviceForProduct(OmaoProductId.omaoOne), isFalse);
  });

  test('device.connection-store.preserves-other-product-on-reconnect', () async {
    final registry = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: <Override>[
        bleConnectionRegistryProvider.overrideWithValue(registry),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });

    container.read(deviceConnectionStoreProvider);
    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'one-a',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'OMAO-ONE A',
        batteryLevel: 80,
      ),
      _connection(
        logicalDeviceId: 'mio-a',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        displayName: 'OMAO-MIO A',
        batteryLevel: 56,
      ),
    ]);
    await _flush();
    container.read(deviceConnectionStoreProvider.notifier).selectCurrent('mio-a');

    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'mio-a',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        displayName: 'OMAO-MIO A',
        batteryLevel: 55,
        connectionSessionId: 2,
      ),
      _connection(
        logicalDeviceId: 'one-a',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'OMAO-ONE A',
        batteryLevel: 79,
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      ),
    ]);
    await _flush();

    final state = container.read(deviceConnectionStoreProvider);
    expect(state.selectedLogicalDeviceId, 'mio-a');
    expect(state.deviceOf('mio-a')?.connectionSessionId, 2);
    expect(state.deviceOf('mio-a')?.batteryLevel, 55);
    expect(state.deviceOf('one-a')?.connectionState, BleConnectionState.reconnecting);
    expect(state.activeDeviceForProduct(OmaoProductId.omaoMio)?.logicalDeviceId, 'mio-a');
  });
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

BleManagedConnection _connection({
  required String logicalDeviceId,
  required String profileId,
  required String displayName,
  required int batteryLevel,
  BleConnectionState state = BleConnectionState.ready,
  bool isOutputAvailable = true,
  int connectionSessionId = 1,
}) => BleManagedConnection(
  logicalDeviceId: logicalDeviceId,
  platformDeviceId: 'platform-$logicalDeviceId',
  identityType: BleLogicalDeviceIdentityType.platformDeviceId,
  connectionSessionId: connectionSessionId,
  state: state,
  displayName: displayName,
  isOutputAvailable: isOutputAvailable,
  deviceInfo: <String, dynamic>{
    'deviceName': displayName,
    'batteryLevel': batteryLevel,
  },
  serialNumber: 'serial-$logicalDeviceId',
  connectionRecord: BleConnectionRecordContext(
    profileId: profileId,
    connectionSessionId: connectionSessionId,
    connectedAt: DateTime(2026),
  ),
);

class _SnapshotRegistry extends BleConnectionRegistry {
  _SnapshotRegistry()
    : super(
        discoveryService: _UnusedDiscovery(),
        managerFactory: _unusedManagerFactory,
        identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
      );

  final _connections = StreamController<List<BleManagedConnection>>.broadcast();
  List<BleManagedConnection> _snapshot = const <BleManagedConnection>[];

  @override
  Stream<List<BleManagedConnection>> watchConnections() async* {
    yield List<BleManagedConnection>.unmodifiable(_snapshot);
    yield* _connections.stream;
  }

  void emitConnections(List<BleManagedConnection> connections) {
    _snapshot = List<BleManagedConnection>.unmodifiable(connections);
    _connections.add(_snapshot);
  }

  @override
  Future<void> dispose() async {
    await _connections.close();
    await super.dispose();
  }
}

Never _unusedManagerFactory() => throw UnimplementedError();

class _UnusedDiscovery implements BleDeviceDiscovery {
  @override
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request) =>
      const Stream<List<BleDiscoveredDevice>>.empty();

  @override
  Future<void> stop() async {}
}
