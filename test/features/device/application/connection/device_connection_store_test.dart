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
import 'package:omao_app/features/device/application/connection/device_detail_provider.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/application/providers/device_binding_providers.dart';
import 'package:omao_app/features/device/application/connection/selected_device_context_provider.dart';
import 'package:omao_app/features/device/application/control/device_control_access.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/signal_arbitration_policy.dart';
import 'package:omao_app/features/device/application/control/signal_control_coordinator.dart';
import 'package:omao_app/features/device/application/status/device_status_provider.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_status.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/features/device/data/device_binding_repository_impl.dart';
import 'package:omao_app/features/device/domain/models/device_binding.dart';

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
    expect(context.configurationScope, ConfigurationScope.omaoMio);
    expect(context.capabilitySource, DeviceCapabilitySource.bindingCache);
  });

  test(
    'device.status.remaining-time.reports-value-pending-and-read-failure',
    () async {
      final registry = _SnapshotRegistry();
      final container = ProviderContainer(
        overrides: [bleConnectionRegistryProvider.overrideWithValue(registry)],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });
      container.read(deviceConnectionStoreProvider);
      expect(
        container
            .read(deviceStatusProvider('missing'))
            .remainingTime
            .availability,
        DeviceStatusAvailability.deviceMissing,
      );

      registry.emitConnections(<BleManagedConnection>[
        _connection(
          logicalDeviceId: 'mio',
          profileId: OmaoMioBleProfileConfiguration.profileId,
          displayName: 'OMAO-MIO',
          batteryLevel: 50,
          remainingTimeMinutes: 9,
        ),
      ]);
      await _flush();
      expect(
        container.read(deviceStatusProvider('mio')).remainingTime,
        isA<DeviceStatusValue<int>>()
            .having(
              (value) => value.availability,
              'availability',
              DeviceStatusAvailability.available,
            )
            .having((value) => value.value, 'value', 9),
      );
      expect(
        container.read(deviceStatusProvider('mio')).batteryLevel.value,
        50,
      );

      registry.emitConnections(<BleManagedConnection>[
        _connection(
          logicalDeviceId: 'mio',
          profileId: OmaoMioBleProfileConfiguration.profileId,
          displayName: 'OMAO-MIO',
          batteryLevel: 50,
          remainingTimeFailure: 'readFailed',
        ),
      ]);
      await _flush();
      expect(
        container.read(deviceStatusProvider('mio')).remainingTime.availability,
        DeviceStatusAvailability.readFailed,
      );

      registry.emitConnections(<BleManagedConnection>[
        _connection(
          logicalDeviceId: 'mio',
          profileId: OmaoMioBleProfileConfiguration.profileId,
          displayName: 'OMAO-MIO',
          batteryLevel: 50,
        ),
      ]);
      await _flush();
      expect(
        container.read(deviceStatusProvider('mio')).remainingTime.availability,
        DeviceStatusAvailability.pending,
      );

      registry.emitConnections(<BleManagedConnection>[
        _connection(
          logicalDeviceId: 'unknown',
          profileId: 'unknown.profile',
          displayName: 'Unknown',
          batteryLevel: 50,
        ),
      ]);
      await _flush();
      expect(
        container
            .read(deviceStatusProvider('unknown'))
            .remainingTime
            .availability,
        DeviceStatusAvailability.unsupported,
      );
    },
  );

  test('device.detail.aggregates-explicit-device-facts', () async {
    final registry = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: [bleConnectionRegistryProvider.overrideWithValue(registry)],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });
    container.read(deviceConnectionStoreProvider);
    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'mio',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        displayName: 'OMAO-MIO',
        batteryLevel: 50,
        remainingTimeMinutes: 9,
        connectionSessionId: 7,
      ),
    ]);
    await _flush();

    final detail = await container.read(deviceDetailProvider('mio').future);
    expect(detail.context.logicalDeviceId, 'mio');
    expect(detail.runtime?.connectionSessionId, 7);
    expect(detail.runtime?.connectionState, DeviceConnectionState.ready);
    expect(detail.status.batteryLevel.value, 50);
    expect(detail.status.remainingTime.value, 9);
    expect(
      detail.target,
      isA<DeviceTargetAvailable>()
          .having(
            (availability) => availability.target.logicalDeviceId,
            'id',
            'mio',
          )
          .having(
            (availability) => availability.target.connectionSessionId,
            'session',
            7,
          ),
    );

    registry.emitConnections(const <BleManagedConnection>[]);
    await _flush();
    expect(container.read(deviceRuntimeProvider('mio')), isNull);
    expect(
      container.read(deviceTargetProvider('mio')),
      isA<DeviceTargetUnavailable>().having(
        (availability) => availability.reason,
        'reason',
        DeviceTargetUnavailableReason.deviceMissing,
      ),
    );
  });

  test(
    'device.connection-facts.exposes-typed-current-and-ready-devices',
    () async {
      final registry = _SnapshotRegistry();
      final container = ProviderContainer(
        overrides: [bleConnectionRegistryProvider.overrideWithValue(registry)],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });
      container.read(deviceConnectionStoreProvider);
      registry.emitConnections(<BleManagedConnection>[
        _connection(
          logicalDeviceId: 'mio-ready',
          profileId: OmaoMioBleProfileConfiguration.profileId,
          displayName: 'OMAO-MIO',
          batteryLevel: 50,
        ),
        _connection(
          logicalDeviceId: 'one-connecting',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          displayName: 'OMAO-ONE',
          batteryLevel: 80,
          state: BleConnectionState.connecting,
          isOutputAvailable: false,
        ),
      ]);
      await _flush();

      expect(
        container
            .read(deviceConnectionFactsProvider)
            .readyOutputDevices
            .map((device) => device.logicalDeviceId),
        ['mio-ready'],
      );
      expect(
        container.read(deviceCurrentTargetProvider).availability,
        DeviceCurrentTargetAvailability.noSelection,
      );

      container
          .read(deviceConnectionStoreProvider.notifier)
          .selectCurrent('mio-ready');
      expect(
        container
            .read(deviceConnectionFactsProvider)
            .currentOutputDevice
            ?.product,
        OmaoProductId.omaoMio,
      );
      expect(container.read(deviceCurrentTargetProvider).isAvailable, isTrue);
    },
  );

  test('device.runtime-catalog.exposes-sorted-read-only-snapshots', () async {
    final registry = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: [bleConnectionRegistryProvider.overrideWithValue(registry)],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
    });
    container.read(deviceConnectionStoreProvider);
    var directoryUpdates = 0;
    final directorySubscription = container.listen(
      deviceConnectionRuntimeCatalogProvider,
      (_, __) => directoryUpdates += 1,
    );
    addTearDown(directorySubscription.close);

    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'zeta',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        displayName: 'Zeta',
        batteryLevel: 10,
        connectionSessionId: 2,
      ),
      _connection(
        logicalDeviceId: 'alpha',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'Alpha',
        batteryLevel: 90,
        state: BleConnectionState.connecting,
        isOutputAvailable: false,
        connectionSessionId: 3,
      ),
    ]);
    await _flush();

    final catalog = container.read(deviceConnectionRuntimeCatalogProvider);
    expect(catalog.devices.map((device) => device.logicalDeviceId), [
      'alpha',
      'zeta',
    ]);
    expect(catalog.readyOutputDevices.map((device) => device.logicalDeviceId), [
      'zeta',
    ]);
    expect(catalog.deviceOf('zeta')?.connectionSessionId, 2);
    expect(
      container.read(deviceRuntimeProvider('alpha'))?.displayName,
      'Alpha',
    );
    expect(catalog.deviceOf('missing'), isNull);
    expect(
      () => catalog.devices.add(catalog.devices.first),
      throwsUnsupportedError,
    );

    registry.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'zeta',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        displayName: 'Zeta',
        batteryLevel: 11,
        connectionSessionId: 2,
      ),
      _connection(
        logicalDeviceId: 'alpha',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        displayName: 'Alpha',
        batteryLevel: 91,
        state: BleConnectionState.connecting,
        isOutputAvailable: false,
        connectionSessionId: 3,
      ),
    ]);
    await _flush();
    expect(directoryUpdates, 1);
  });

  test(
    'device.selected-context.projects-target-capability-and-scope',
    () async {
      final registry = _SnapshotRegistry();
      final container = ProviderContainer(
        overrides: [bleConnectionRegistryProvider.overrideWithValue(registry)],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });

      container.read(deviceConnectionStoreProvider);
      expect(
        container.read(selectedDeviceContextProvider).target.availability,
        DeviceCurrentTargetAvailability.noSelection,
      );
      expect(container.read(selectedDeviceContextProvider).context, isNull);

      registry.emitConnections(<BleManagedConnection>[
        _connection(
          logicalDeviceId: 'mio',
          profileId: OmaoMioBleProfileConfiguration.profileId,
          displayName: 'OMAO-MIO',
          batteryLevel: 50,
          connectionSessionId: 7,
        ),
      ]);
      await _flush();
      container
          .read(deviceConnectionStoreProvider.notifier)
          .selectCurrent('mio');
      await container.read(deviceContextProvider('mio').future);

      final selected = container.read(selectedDeviceContextProvider);
      expect(selected.logicalDeviceId, 'mio');
      expect(selected.connectionSessionId, 7);
      expect(selected.isProduct(OmaoProductId.omaoMio), isTrue);
      expect(selected.configurationScope, ConfigurationScope.omaoMio);
      expect(selected.supportsChannel(WaveformChannel.vibration), isTrue);
      expect(selected.supportsChannel(WaveformChannel.swing), isFalse);
      expect(selected.isOutputAvailable, isTrue);
    },
  );

  test(
    'device.selected-context.session-change.requires-fresh-context',
    () async {
      final registry = _SnapshotRegistry();
      final container = ProviderContainer(
        overrides: [bleConnectionRegistryProvider.overrideWithValue(registry)],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });
      container.read(deviceConnectionStoreProvider);
      registry.emitConnections(<BleManagedConnection>[
        _connection(
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          displayName: 'OMAO-ONE',
          batteryLevel: 80,
          connectionSessionId: 7,
        ),
      ]);
      await _flush();
      container
          .read(deviceConnectionStoreProvider.notifier)
          .selectCurrent('one');
      final previousContext = await container.read(
        deviceContextProvider('one').future,
      );
      expect(
        container.read(selectedDeviceContextProvider).isOutputAvailable,
        isTrue,
      );

      registry.emitConnections(<BleManagedConnection>[
        _connection(
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          displayName: 'OMAO-ONE',
          batteryLevel: 80,
          connectionSessionId: 8,
        ),
      ]);
      await _flush();

      final currentTarget = container.read(deviceCurrentTargetProvider);
      expect(currentTarget.connectionSessionId, 8);
      expect(
        SelectedDeviceContext(
          target: currentTarget,
          context: const AsyncLoading<DeviceContext>(),
        ).isOutputAvailable,
        isTrue,
      );
      expect(
        SelectedDeviceContext(
          target: currentTarget,
          context: AsyncData(previousContext),
        ).isOutputAvailable,
        isTrue,
      );

      await container.read(deviceContextProvider('one').future);
      expect(
        container.read(selectedDeviceContextProvider).isOutputAvailable,
        isTrue,
      );
    },
  );

  test('device.control.current-target.rejects-unavailable', () async {
    final registry = DeviceSignalControlRegistry();
    addTearDown(registry.dispose);
    final access = DeviceControlAccess(
      registry: registry,
      currentTarget: () => DeviceConnectionStoreState().currentTarget,
    );

    final result = await access.handle(
      const SelectSignalMode(SignalMode.preset),
    );

    expect(
      result,
      isA<SignalControlRejected>()
          .having(
            (result) => result.failure,
            'failure',
            SignalControlFailure.connectionUnavailable,
          )
          .having((result) => result.reason, 'reason', 'noSelection'),
    );
  });

  test('controller.mode-entry.preset-uses-device-control-access', () async {
    final registry = DeviceSignalControlRegistry();
    addTearDown(registry.dispose);
    final target =
        DeviceConnectionStoreState(
          selectedLogicalDeviceId: 'one',
          devicesByLogicalDeviceId: {
            'one': DeviceConnectionViewState.fromManagedConnection(
              _connection(
                logicalDeviceId: 'one',
                profileId: OmaoOneBleProfileConfiguration.profileId,
                displayName: 'OMAO-ONE',
                batteryLevel: 80,
                connectionSessionId: 1,
              ),
            ),
          },
        ).currentTarget;
    final access = DeviceControlAccess(
      registry: registry,
      currentTarget: () => target,
    );

    final result = await access.handle(
      const SelectSignalMode(SignalMode.preset),
    );

    expect(
      result,
      isA<SignalControlRejected>()
          .having(
            (result) => result.failure,
            'failure',
            SignalControlFailure.connectionUnavailable,
          )
          .having(
            (result) => result.reason,
            'reason',
            'controlDomainUnavailable',
          ),
    );
  });

  test('device.control.current-target.routes-available-target', () async {
    final registry = _RecordingDeviceControlRegistry();
    addTearDown(registry.dispose);
    final target =
        DeviceConnectionStoreState(
          selectedLogicalDeviceId: 'mio',
          devicesByLogicalDeviceId: <String, DeviceConnectionViewState>{
            'mio': DeviceConnectionViewState.fromManagedConnection(
              _connection(
                logicalDeviceId: 'mio',
                profileId: OmaoMioBleProfileConfiguration.profileId,
                displayName: 'OMAO-MIO',
                batteryLevel: 50,
                connectionSessionId: 7,
              ),
            ),
          },
        ).currentTarget;
    final access = DeviceControlAccess(
      registry: registry,
      currentTarget: () => target,
    );

    final result = await access.handle(
      const SelectSignalMode(SignalMode.preset),
    );

    expect(registry.receivedTarget?.logicalDeviceId, 'mio');
    expect(registry.receivedTarget?.connectionSessionId, 7);
    expect(registry.receivedIntent, isA<SelectSignalMode>());
    expect(result, isA<SignalControlApplied>());
  });

  test(
    'device.context.persisted-binding.restores-offline-capability',
    () async {
      final registry = _SnapshotRegistry();
      final database = TestDatabase();
      final repository = DeviceBindingRepositoryImpl(database.db.userDao);
      final container = ProviderContainer(
        overrides: [
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceBindingRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await database.close();
      });
      await repository.saveResolved(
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
      expect(context.configurationScope, ConfigurationScope.omaoOne);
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
    expect(
      container.read(deviceRuntimeProvider('one'))?.connectionSessionId,
      3,
    );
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
    expect(
      container.read(deviceRuntimeProvider('one'))?.connectionSessionId,
      3,
    );
    expect(
      container.read(deviceRuntimeProvider('one'))?.isOutputAvailable,
      isTrue,
    );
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
            (ref) async => DeviceBinding(
              deviceId: binding.deviceId,
              logicalDeviceId: 'old',
              profileId: binding.profileId,
              capabilityVersion: null,
              deviceName: binding.deviceName,
              boundAt: binding.boundAt,
              identityStatus: binding.identityStatus,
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
      expect(offline.configurationScope, ConfigurationScope.omaoOne);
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
      expect(
        container.read(deviceRuntimeProvider('one'))?.connectionSessionId,
        2,
      );
      expect(
        container.read(deviceRuntimeProvider('one'))?.isOutputAvailable,
        isTrue,
      );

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
        container.read(deviceRuntimeProvider('one'))?.connectionState,
        DeviceConnectionState.reconnecting,
      );
      expect(
        container.read(deviceRuntimeProvider('one'))?.isOutputAvailable,
        isFalse,
      );
    },
  );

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
    expect(oneContext.configurationScope, ConfigurationScope.omaoOne);
    expect(
      container.read(deviceRuntimeProvider('one-a'))?.isOutputAvailable,
      isTrue,
    );
    final mioContext = await container.read(
      deviceContextProvider('mio-a').future,
    );
    expect(mioContext.capability?.supportedChannels, [
      WaveformChannel.vibration,
    ]);
    expect(mioContext.configurationScope, ConfigurationScope.omaoMio);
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
  int? remainingTimeMinutes,
  String? remainingTimeFailure,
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
    if (remainingTimeMinutes != null) 'remainingTime': remainingTimeMinutes,
    if (remainingTimeFailure != null)
      'remainingTimeFailure': remainingTimeFailure,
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

class _RecordingDeviceControlRegistry extends DeviceSignalControlRegistry {
  DeviceSignalControlTarget? receivedTarget;
  SignalControlIntent? receivedIntent;

  @override
  Future<SignalControlResult> handle(
    DeviceSignalControlTarget target,
    SignalControlIntent intent,
  ) {
    receivedTarget = target;
    receivedIntent = intent;
    return Future<SignalControlResult>.value(
      const SignalControlApplied(mode: SignalMode.preset),
    );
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
