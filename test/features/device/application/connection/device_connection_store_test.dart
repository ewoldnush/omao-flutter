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
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/device_binding.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';

import '../../../../support/test_database.dart';

void main() {
  test('device.context.mio-binding.restores-vibration-only', () async {
    final registry = _SnapshotRegistry();
    final binding = DeviceBinding(
      deviceId: 'mio',
      logicalDeviceId: 'mio',
      profileId: OmaoMioBleProfileConfiguration.profileId,
      capabilityVersion: 1,
      deviceName: 'MIO',
      boundAt: DateTime(2026),
      identityStatus: DeviceBindingIdentityStatus.resolved,
    );
    final container = ProviderContainer(
      overrides: [
        bleConnectionRegistryProvider.overrideWithValue(registry),
        deviceBindingByLogicalDeviceProvider(
          'mio',
        ).overrideWith((ref) async => binding),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });
    final subscription = container.listen(
      deviceContextProvider('mio'),
      (_, __) {},
    );
    addTearDown(subscription.close);
    final context = await container.read(deviceContextProvider('mio').future);
    expect(context.capability?.supportedChannels, [WaveformChannel.vibration]);
    expect(context.configurationScope, 'omao_mio');
    expect(context.capabilitySource, DeviceCapabilitySource.bindingCache);
    expect(context.isOutputAvailable, isFalse);
  });

  test(
    'device.context.persisted-binding.restores-offline-capability',
    () async {
      final registry = _SnapshotRegistry();
      final database = TestDatabase();
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final container = ProviderContainer(
        overrides: [
          bleConnectionRegistryProvider.overrideWithValue(registry),
          controllerRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await database.close();
      });
      await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'one-platform',
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          capabilityVersion: 1,
          deviceName: 'ONE',
          boundAt: DateTime(2026),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );
      final subscription = container.listen(
        deviceContextProvider('one'),
        (_, __) {},
      );
      addTearDown(subscription.close);
      final context = await container.read(deviceContextProvider('one').future);
      expect(context.capabilitySource, DeviceCapabilitySource.bindingCache);
      expect(context.capability?.supportedChannels, [
        WaveformChannel.swing,
        WaveformChannel.vibration,
      ]);
      expect(context.configurationScope, 'omao_one');
      expect(context.isOutputAvailable, isFalse);
    },
  );

  test('device.context.binding.rejects-unconfirmed-capabilities', () async {
    final registry = _SnapshotRegistry();
    DeviceBinding binding(
      String id, {
      String? profileId,
      int? version,
      bool active = true,
      DeviceBindingIdentityStatus identity =
          DeviceBindingIdentityStatus.resolved,
    }) => DeviceBinding(
      deviceId: id,
      logicalDeviceId: id,
      deviceName: id,
      boundAt: DateTime(2026),
      profileId: profileId,
      capabilityVersion: version,
      isActive: active,
      identityStatus: identity,
    );
    final container = ProviderContainer(
      overrides: [
        bleConnectionRegistryProvider.overrideWithValue(registry),
        deviceBindingByLogicalDeviceProvider(
          'missing',
        ).overrideWith((ref) async => null),
        deviceBindingByLogicalDeviceProvider(
          'inactive',
        ).overrideWith((ref) async => binding('inactive', active: false)),
        deviceBindingByLogicalDeviceProvider('legacy').overrideWith(
          (ref) async => binding(
            'legacy',
            profileId: OmaoOneBleProfileConfiguration.profileId,
            version: 1,
            identity: DeviceBindingIdentityStatus.legacy,
          ),
        ),
        deviceBindingByLogicalDeviceProvider('unknown').overrideWith(
          (ref) async =>
              binding('unknown', profileId: 'unknown.profile', version: 1),
        ),
        deviceBindingByLogicalDeviceProvider('future').overrideWith(
          (ref) async => binding(
            'future',
            profileId: OmaoOneBleProfileConfiguration.profileId,
            version: 2,
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });
    for (final entry
        in {
          'missing': DeviceContextUnavailableReason.bindingNotFound,
          'inactive': DeviceContextUnavailableReason.bindingNotFound,
          'legacy': DeviceContextUnavailableReason.identityUnconfirmed,
          'unknown': DeviceContextUnavailableReason.unknownProfile,
          'future': DeviceContextUnavailableReason.unsupportedCapabilityVersion,
        }.entries) {
      final subscription = container.listen(
        deviceContextProvider(entry.key),
        (_, __) {},
      );
      final context = await container.read(
        deviceContextProvider(entry.key).future,
      );
      expect(context.unavailableReason, entry.value, reason: entry.key);
      expect(context.capability, isNull);
      expect(context.configurationScope, isNull);
      expect(context.isOutputAvailable, isFalse);
      subscription.close();
    }
  });

  test('device.context.stale-binding.keeps-confirmed-session', () async {
    final registry = _SnapshotRegistry();
    final pending = Completer<DeviceBinding?>();
    final container = ProviderContainer(
      overrides: [
        bleConnectionRegistryProvider.overrideWithValue(registry),
        deviceBindingByLogicalDeviceProvider(
          'one',
        ).overrideWith((ref) => pending.future),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });
    final subscription = container.listen(
      deviceContextProvider('one'),
      (_, __) {},
    );
    addTearDown(subscription.close);
    await _flush();
    registry.emitConnections([
      _connection(
        logicalDeviceId: 'one',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'ONE',
        batteryLevel: 80,
        connectionSessionId: 3,
      ),
    ]);
    await _flush();
    var context = await container.read(deviceContextProvider('one').future);
    expect(
      context.capabilitySource,
      DeviceCapabilitySource.confirmedConnection,
    );
    expect(context.connectionSessionId, 3);
    pending.complete(
      DeviceBinding(
        deviceId: 'one',
        logicalDeviceId: 'one',
        deviceName: 'ONE',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        capabilityVersion: 2,
        identityStatus: DeviceBindingIdentityStatus.resolved,
        boundAt: DateTime(2026),
      ),
    );
    await _flush();
    context = await container.read(deviceContextProvider('one').future);
    expect(
      context.capabilitySource,
      DeviceCapabilitySource.confirmedConnection,
    );
    expect(context.connectionSessionId, 3);
    expect(context.isOutputAvailable, isTrue);
  });

  test(
    'device.context.connection.transitions-between-cache-and-session',
    () async {
      final registry = _SnapshotRegistry();
      final binding = DeviceBinding(
        deviceId: 'platform-one',
        logicalDeviceId: 'one',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        capabilityVersion: 1,
        deviceName: 'ONE',
        boundAt: DateTime(2026),
        identityStatus: DeviceBindingIdentityStatus.resolved,
      );
      final container = ProviderContainer(
        overrides: [
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceBindingByLogicalDeviceProvider(
            'one',
          ).overrideWith((ref) async => binding),
          deviceBindingByLogicalDeviceProvider('old').overrideWith(
            (ref) async => binding.copyWith(
              logicalDeviceId: 'old',
              capabilityVersion: null,
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });
      final oneSubscription = container.listen(
        deviceContextProvider('one'),
        (_, __) {},
      );
      final oldSubscription = container.listen(
        deviceContextProvider('old'),
        (_, __) {},
      );
      addTearDown(oneSubscription.close);
      addTearDown(oldSubscription.close);
      final offline = await container.read(deviceContextProvider('one').future);
      expect(offline.capabilitySource, DeviceCapabilitySource.bindingCache);
      expect(offline.configurationScope, 'omao_one');
      expect(offline.isOutputAvailable, isFalse);
      final old = await container.read(deviceContextProvider('old').future);
      expect(old.capability, isNull);
      expect(
        old.unavailableReason,
        DeviceContextUnavailableReason.unsupportedCapabilityVersion,
      );

      registry.emitConnections([
        _connection(
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          displayName: 'ONE',
          batteryLevel: 80,
          connectionSessionId: 2,
        ),
      ]);
      await _flush();
      final online = await container.read(deviceContextProvider('one').future);
      expect(
        online.capabilitySource,
        DeviceCapabilitySource.confirmedConnection,
      );
      expect(online.connectionSessionId, 2);
      expect(online.isOutputAvailable, isTrue);

      registry.emitConnections([
        _connection(
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          displayName: 'ONE',
          batteryLevel: 80,
          connectionSessionId: 2,
          state: BleConnectionState.reconnecting,
          isOutputAvailable: false,
        ),
      ]);
      await _flush();
      final reconnecting = await container.read(
        deviceContextProvider('one').future,
      );
      expect(
        reconnecting.capabilitySource,
        DeviceCapabilitySource.bindingCache,
      );
      expect(
        reconnecting.connectionState,
        DeviceContextConnectionState.reconnecting,
      );
      expect(reconnecting.isOutputAvailable, isFalse);
    },
  );

  test(
    'device.context.ready-unknown-profile.blocks-binding-fallback',
    () async {
      final registry = _SnapshotRegistry();
      final binding = DeviceBinding(
        deviceId: 'platform-one',
        logicalDeviceId: 'one',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        capabilityVersion: 1,
        deviceName: 'ONE',
        boundAt: DateTime(2026),
        identityStatus: DeviceBindingIdentityStatus.resolved,
      );
      final container = ProviderContainer(
        overrides: [
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceBindingByLogicalDeviceProvider(
            'one',
          ).overrideWith((ref) async => binding),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });
      final subscription = container.listen(
        deviceContextProvider('one'),
        (_, __) {},
      );
      addTearDown(subscription.close);
      registry.emitConnections([
        _connection(
          logicalDeviceId: 'one',
          profileId: 'unknown.profile',
          displayName: 'Unknown ONE',
          batteryLevel: 80,
        ),
      ]);
      await _flush();

      final context = await container.read(deviceContextProvider('one').future);
      expect(context.connectionState, DeviceContextConnectionState.ready);
      expect(
        context.unavailableReason,
        DeviceContextUnavailableReason.unknownProfile,
      );
      expect(context.capability, isNull);
      expect(context.configurationScope, isNull);
      expect(context.capabilitySource, isNull);
      expect(context.isOutputAvailable, isFalse);
    },
  );

  test('device.context.ready-without-output.blocks-control', () async {
    final registry = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: [
        bleConnectionRegistryProvider.overrideWithValue(registry),
        deviceBindingByLogicalDeviceProvider(
          'mio',
        ).overrideWith((ref) async => null),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });
    final subscription = container.listen(
      deviceContextProvider('mio'),
      (_, __) {},
    );
    addTearDown(subscription.close);
    registry.emitConnections([
      _connection(
        logicalDeviceId: 'mio',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        displayName: 'MIO',
        batteryLevel: 60,
        connectionSessionId: 9,
        isOutputAvailable: false,
      ),
    ]);
    await _flush();

    final context = await container.read(deviceContextProvider('mio').future);
    expect(context.connectionState, DeviceContextConnectionState.ready);
    expect(context.connectionSessionId, 9);
    expect(
      context.capabilitySource,
      DeviceCapabilitySource.confirmedConnection,
    );
    expect(context.capability?.supportedChannels, [WaveformChannel.vibration]);
    expect(context.configurationScope, 'omao_mio');
    expect(context.unavailableReason, isNull);
    expect(context.isOutputAvailable, isFalse);
  });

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
    expect(
      state.devicesByLogicalDeviceId.keys,
      containsAll(<String>['one-a', 'mio-a']),
    );
    final oneContext = await container.read(
      deviceContextProvider('one-a').future,
    );
    expect(
      oneContext.capabilitySource,
      DeviceCapabilitySource.confirmedConnection,
    );
    expect(oneContext.capability?.supportedChannels, [
      WaveformChannel.swing,
      WaveformChannel.vibration,
    ]);
    expect(oneContext.configurationScope, 'omao_one');
    expect(oneContext.isOutputAvailable, isTrue);
    final mioContext = await container.read(
      deviceContextProvider('mio-a').future,
    );
    expect(mioContext.capability?.supportedChannels, [
      WaveformChannel.vibration,
    ]);
    expect(mioContext.configurationScope, 'omao_mio');
    expect(
      mioContext.capabilitySource,
      DeviceCapabilitySource.confirmedConnection,
    );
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

  test(
    'device.connection-store.rejects-unknown-target-without-fallback',
    () async {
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
    },
  );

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
    expect(
      state.hasConflictingDevicesForProduct(OmaoProductId.omaoOne),
      isTrue,
    );
    expect(state.activeDeviceForProduct(OmaoProductId.omaoOne), isNull);
    expect(state.hasReadyDeviceForProduct(OmaoProductId.omaoOne), isFalse);
    final context = await container.read(deviceContextProvider('one-a').future);
    expect(
      context.unavailableReason,
      DeviceContextUnavailableReason.conflictingDevices,
    );
    expect(context.capability, isNull);
    expect(context.isOutputAvailable, isFalse);
  });

  test(
    'device.connection-store.preserves-other-product-on-reconnect',
    () async {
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
      container
          .read(deviceConnectionStoreProvider.notifier)
          .selectCurrent('mio-a');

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
      expect(
        state.deviceOf('one-a')?.connectionState,
        BleConnectionState.reconnecting,
      );
      expect(
        state.activeDeviceForProduct(OmaoProductId.omaoMio)?.logicalDeviceId,
        'mio-a',
      );
    },
  );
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
