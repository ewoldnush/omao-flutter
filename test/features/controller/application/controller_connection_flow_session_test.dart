import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_connection_recovery_coordinator.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_session.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/ble_signal_frame_encoder.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/controller/application/providers/controller_product_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/device/application/providers/device_history_providers.dart';
import 'package:omao_app/features/device/application/providers/device_binding_providers.dart';
import 'package:omao_app/features/device/application/providers/device_product_history_providers.dart';
import 'package:omao_app/features/device/application/connection/device_connection_orchestrator.dart';
import 'package:omao_app/features/device/application/connection/device_connection_policy.dart';
import 'package:omao_app/features/device/data/device_binding_repository_impl.dart';
import 'package:omao_app/features/device/domain/models/device_binding.dart'
    as device_binding;
import 'package:omao_app/features/device/domain/models/device_history_record.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_product_history.dart';
import 'package:omao_app/features/device/domain/repositories/device_history_repository.dart';
import 'package:omao_app/features/device/domain/repositories/device_product_history_repository.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/application/status/device_status_provider.dart';
import 'package:omao_app/features/device/domain/models/device_status.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

DeviceDiscoveryCandidate _publicCandidate(
  ProviderContainer container,
  String displayName, {
  int? rssi,
}) {
  final candidates = container
      .read(controllerConnectionFlowProvider)
      .devices
      .where(
        (candidate) =>
            candidate.displayName == displayName &&
            (rssi == null || candidate.rssi == rssi),
      )
      .toList(growable: false);
  expect(candidates, hasLength(1));
  return candidates.single;
}

/// The production policy auto-connects one eligible result after a grace
/// period. Tests that exercise the explicit UI action therefore advertise a
/// second result, so they follow the same candidate-selection path as the UI.
BleDeviceCandidate _selectionCompanion(BleDeviceCandidate candidate) =>
    BleDeviceCandidate(
      device: BleDevice(
        id: '${candidate.device.id}-other',
        name: '${candidate.device.name} Other',
        rssi: candidate.device.rssi - 1,
      ),
      candidateProducts: candidate.candidateProducts,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'controller-connection.flow-uses-registry-not-legacy-manager-provider',
    () async {
      final observer = _ProviderCreationObserver();
      final discovery = _RecordingDiscovery(onStop: () {});
      final container = ProviderContainer(
        observers: <ProviderObserver>[observer],
        overrides: <Override>[
          bleDeviceDiscoveryProvider.overrideWithValue(discovery),
        ],
      );
      addTearDown(() async {
        container.dispose();
        discovery.dispose();
      });

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      container.read(controllerConnectionFlowProvider);
      await Future<void>.delayed(Duration.zero);

      expect(observer.created, contains(bleConnectionRegistryProvider));
    },
  );

  test(
    'device.connection-orchestration.multiple-candidates.await-selection',
    () async {
      final resources = TestResources();
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('device-user');
      final coordinator = container.read(
        deviceConnectionCoordinatorProvider.notifier,
      );
      await coordinator.startDiscovery();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(const <BleDeviceCandidate>[
        BleDeviceCandidate(
          device: BleDevice(id: 'lower-rssi', name: 'OMAO A', rssi: -60),
        ),
        BleDeviceCandidate(
          device: BleDevice(id: 'higher-rssi', name: 'OMAO B', rssi: -40),
        ),
      ]);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(deviceConnectionCoordinatorProvider);
      expect(state.awaitingCandidateSelection, isTrue);
      expect(state.isDiscovering, isFalse);
      expect(state.candidates.map((candidate) => candidate.device.id), <String>[
        'higher-rssi',
        'lower-rssi',
      ]);
      expect(manager.disconnectAndScanEvents, contains('stopScan'));
    },
  );

  test(
    'controller-connection.termination-rejects-late-scan-and-connect',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          // This test projects Registry lifecycle only. It has no user
          // storage fixture, so keep Flow's optional binding lookup from
          // invoking the SharedPreferences platform channel.
          userStorageNotifierProvider.overrideWith(_LoadingUserStorage.new),
        ],
      );
      addTearDown(resources.dispose);

      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('controller-user');
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      const device = BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40);
      const candidate = BleDeviceCandidate(device: device);

      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult([candidate]);
      await Future<void>.delayed(Duration.zero);
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .devices
            .map((device) => device.displayName),
        <String>[candidate.device.name],
      );

      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      await Future<void>.delayed(Duration.zero);
      manager.emitScanResult([candidate]);
      await Future<void>.delayed(Duration.zero);
      expect(manager.connectCandidateCalls, 0);
      expect(container.read(controllerConnectionFlowProvider).devices, isEmpty);
    },
  );

  test(
    'controller.connection.logout.ignores-late-connection-failure',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager()..blockConnect(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          userStorageNotifierProvider.overrideWith(_LoadingUserStorage.new),
        ],
      );
      addTearDown(resources.dispose);

      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('controller-user');
      const device = BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40);
      const candidate = BleDeviceCandidate(device: device);
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);
      await Future<void>.delayed(Duration.zero);
      final connect = flow.connectCandidate(
        _publicCandidate(container, candidate.device.name),
      );
      await manager.connectStarted.future;

      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      manager.failConnect(candidate);
      await connect;
      manager.emitConnectionState(BleConnectionState.ready);
      manager.emitDeviceInfo(<String, dynamic>{
        'deviceName': 'Old account device',
        'batteryLevel': 100,
      });
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).errorMessage,
        isNull,
      );
      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
      expect(
        container.read(controllerConnectionFlowProvider).deviceName,
        'OMAO',
      );
      expect(
        container.read(deviceConnectionRuntimeCatalogProvider).devices,
        isEmpty,
      );
    },
  );

  test(
    'controller-connection.disconnect-removes-active-registry-connection',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _NoopDeviceHistoryRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(
            _RecordingDeviceProductHistoryRepository(),
          ),
          oneControllerStateNotifierProvider.overrideWith(
            _FixedControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40),
      );
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(
        _publicCandidate(container, candidate.device.name),
      );
      final logicalDeviceId =
          container
              .read(deviceConnectionRuntimeCatalogProvider)
              .devices
              .single
              .logicalDeviceId;
      expect(logicalDeviceId, isNotNull);

      expect(
        container
            .read(bleConnectionRegistryProvider)
            .connectionOf(logicalDeviceId!),
        isNotNull,
      );
      manager.disconnectAndScanEvents.clear();

      await flow.disconnectDevice(logicalDeviceId);
      await Future<void>.delayed(Duration.zero);

      expect(
        container
            .read(bleConnectionRegistryProvider)
            .connectionOf(logicalDeviceId),
        isNull,
      );
      expect(manager.disconnectAndScanEvents, <String>['disconnect']);
      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
        reason: '即使测试 Manager 未发布断开事件，主动断开也必须自行结束 UI 过渡态。',
      );
    },
  );

  test(
    'controller-connection.multiple-candidate-selection-keeps-discovery-records',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _NoopDeviceHistoryRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(
            _RecordingDeviceProductHistoryRepository(),
          ),
          oneControllerStateNotifierProvider.overrideWith(
            _FixedControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const first = BleDeviceCandidate(
        device: BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40),
      );
      const second = BleDeviceCandidate(
        device: BleDevice(id: 'device-2', name: 'OMAO Test', rssi: -55),
      );
      final flow = container.read(controllerConnectionFlowProvider.notifier);

      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[first]);
      await Future<void>.delayed(Duration.zero);
      manager.emitScanResult(<BleDeviceCandidate>[first, second]);
      await Future<void>.delayed(Duration.zero);

      expect(
        container
            .read(controllerConnectionFlowProvider)
            .isAwaitingDeviceSelection,
        isTrue,
      );

      await flow.connectCandidate(
        _publicCandidate(container, first.device.name, rssi: first.device.rssi),
      );

      expect(manager.connectCandidateCalls, 1);
      expect(manager.lastConnectedCandidate?.device.id, first.device.id);
    },
  );

  test(
    'controller.connection.link-loss.projects-device-lifecycle',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final (:container, :manager, :history, :logicalDeviceId, :deviceName) =
          await _connectRecordedDevice(resources);
      final binding = await container
          .read(deviceBindingRepositoryProvider)
          .getByLogicalDeviceId(logicalDeviceId);
      expect(binding?.logicalDeviceId, logicalDeviceId);
      expect(binding?.platformDeviceId, 'device-1');
      expect(binding?.serialNumber, isNull);
      expect(binding?.profileId, manager.profileId);
      expect(
        binding?.identityStatus,
        device_binding.DeviceBindingIdentityStatus.resolved,
      );
      expect(binding?.deviceName, deviceName);
      expect(
        history.records,
        contains(
          _ConnectionRecord(
            deviceSn: 'device-1',
            logicalDeviceId: logicalDeviceId,
            platformDeviceId: 'device-1',
            deviceModel: deviceName,
          ),
        ),
      );
      manager.emitDeviceInfo({'deviceName': 'Telemetry update'});
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(controllerConnectionFlowProvider).deviceName,
        deviceName,
      );

      manager.emitConnectionState(BleConnectionState.reconnecting);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.connecting,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .connectionStateFor(logicalDeviceId),
        DeviceConnectionState.reconnecting,
      );

      manager.emitConnectionState(BleConnectionState.disconnected);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .connectionStateFor(logicalDeviceId),
        DeviceConnectionState.offline,
      );

      manager.emitConnectionState(BleConnectionState.ready);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .connectionStateFor(logicalDeviceId),
        DeviceConnectionState.offline,
      );
    },
  );

  test('device.status.battery.delivers-initial-and-live-readings', () async {
    final resources = TestResources();
    addTearDown(resources.dispose);
    final connected = await _connectRecordedDevice(
      resources,
      deviceInfo: const {'batteryLevel': 72},
    );
    final status = deviceStatusProvider(connected.logicalDeviceId);

    expect(
      connected.container.read(status).batteryLevel,
      isA<DeviceStatusAvailable<int>>().having(
        (value) => value.value,
        'value',
        72,
      ),
    );

    connected.manager.emitDeviceInfo({'batteryLevel': 88});
    await Future<void>.delayed(Duration.zero);

    expect(
      connected.container.read(status).batteryLevel,
      isA<DeviceStatusAvailable<int>>().having(
        (value) => value.value,
        'value',
        88,
      ),
    );
  });

  test('controller.connection.logout.keeps-other-product-binding', () async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final manager = resources.own(
      _RecordingBleConnectionManager(),
      (manager) => manager.dispose(),
    );
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    final bindingRepository = _BlockingDeviceBindingRepository(
      database.db.userDao,
    );
    await bindingRepository.saveResolved(
      device_binding.DeviceBinding(
        deviceId: 'mio-platform',
        logicalDeviceId: 'mio-logical',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        capabilityVersion: 1,
        deviceName: 'MIO',
        boundAt: DateTime(2026),
        identityStatus: device_binding.DeviceBindingIdentityStatus.resolved,
      ),
    );
    final container = resources.providerContainer(
      overrides: [
        bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
        bleDeviceDiscoveryProvider.overrideWithValue(manager.discoveryService),
        controllerRepositoryProvider.overrideWithValue(repository),
        deviceBindingRepositoryProvider.overrideWithValue(bindingRepository),
        deviceHistoryRepositoryProvider.overrideWithValue(
          _NoopDeviceHistoryRepository(),
        ),
        userStorageNotifierProvider.overrideWith(_LoadingUserStorage.new),
      ],
    );
    addTearDown(resources.dispose);

    container.read(sessionLifecycleProvider).beginSession('controller-user');
    const candidate = BleDeviceCandidate(
      device: BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40),
    );
    final flow = container.read(controllerConnectionFlowProvider.notifier);
    await flow.startScan();
    await manager.waitForDiscoverySubscription();
    manager.emitScanResult(<BleDeviceCandidate>[
      candidate,
      _selectionCompanion(candidate),
    ]);
    await Future<void>.delayed(Duration.zero);

    bindingRepository.blockNextBindingWrite();
    final connecting = flow.connectCandidate(
      _publicCandidate(container, candidate.device.name),
    );
    await bindingRepository.bindingWriteCompleted.future;
    container
        .read(sessionLifecycleProvider)
        .beginTermination(SessionTerminationReason.userLogout);
    bindingRepository.releaseBindingWrite();
    await connecting;

    expect(await bindingRepository.getByLogicalDeviceId('device-1'), isNull);
    expect(
      (await bindingRepository.getByLogicalDeviceId('mio-logical'))?.deviceName,
      'MIO',
    );
  });

  test(
    'controller-connection.rescan-joins-recovery-discovery-without-scan-error',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _NoopDeviceHistoryRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(
            _RecordingDeviceProductHistoryRepository(),
          ),
          oneControllerStateNotifierProvider.overrideWith(
            _FixedControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40),
      );
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(
        _publicCandidate(container, candidate.device.name),
      );

      manager.disconnectAndScanEvents.clear();
      final recovery = manager.locateRecoveryCandidate();
      await manager.waitForSecondDiscoverySubscription();

      await flow.startScan();
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);

      expect((await recovery).device.id, candidate.device.id);
      expect(manager.discoverySubscriptions, 2);
      expect(manager.disconnectAndScanEvents, isNot(contains('stopScan')));
      expect(
        container.read(controllerConnectionFlowProvider).errorMessage,
        isNull,
      );
    },
  );

  test(
    'controller-connection.projects-disconnecting-before-terminal-disconnected',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _NoopDeviceHistoryRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(
            _RecordingDeviceProductHistoryRepository(),
          ),
          oneControllerStateNotifierProvider.overrideWith(
            _FixedControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40),
      );
      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(
        _publicCandidate(container, candidate.device.name),
      );
      final logicalDeviceId =
          container
              .read(deviceConnectionRuntimeCatalogProvider)
              .devices
              .single
              .logicalDeviceId;
      expect(logicalDeviceId, isNotNull);
      manager.emitConnectionState(BleConnectionState.disconnecting);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnecting,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .connectionStateFor(logicalDeviceId!),
        DeviceConnectionState.disconnecting,
      );

      manager.emitConnectionState(BleConnectionState.disconnected);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .connectionStateFor(logicalDeviceId),
        DeviceConnectionState.offline,
      );
    },
  );

  test(
    'controller-connection.uses-profile-candidates-structured-failure-and-active-request-reconnect-policy',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager()
          ..nextConnectionFailure =
              BleConnectionFailureReason.incompatibleDevice,
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const device = BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40);
      const candidate = BleDeviceCandidate(device: device);
      final flow = container.read(controllerConnectionFlowProvider.notifier);

      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(
        _publicCandidate(container, candidate.device.name),
      );

      expect(manager.discoverDevicesCalls, 1);
      expect(manager.lastConnectedCandidate?.device.id, candidate.device.id);
      expect(
        manager.lastConnectionRequest?.reconnectPolicy,
        BleReconnectPolicy.whileRequestIsActive,
      );
      expect(
        container.read(controllerConnectionFlowProvider).errorMessage,
        '设备识别失败，请重新搜索',
      );
      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
    },
  );

  test(
    'device.product-history.connection.records-confirmed-known-product',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
        (manager) => manager.dispose(),
      );
      final recordStarted = Completer<void>();
      final releaseProductHistoryWrite = Completer<void>();
      final products = _RecordingDeviceProductHistoryRepository(
        recordStarted: recordStarted,
        recordGate: releaseProductHistoryWrite,
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _NoopDeviceHistoryRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(products),
          deviceConnectionPolicyProvider.overrideWithValue(
            const DeviceConnectionPolicy(
              autoConnectDelay: Duration.zero,
              maxActiveConnectionsByProduct: <OmaoProductId, int>{
                OmaoProductId.omaoOne: 1,
                OmaoProductId.omaoMio: 1,
              },
            ),
          ),
          oneControllerStateNotifierProvider.overrideWith(
            _FixedControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'one-device', name: 'OMAO-ONE', rssi: -40),
      );
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[candidate]);
      await manager.connectStarted.future;
      await recordStarted.future;
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isNot(isA<DeviceConnectionCompleted>()),
      );
      releaseProductHistoryWrite.complete();
      await Future<void>.delayed(Duration.zero);
      final logicalDeviceId =
          container
              .read(deviceConnectionRuntimeCatalogProvider)
              .devices
              .single
              .logicalDeviceId;
      expect(logicalDeviceId, isNotNull);
      await Future<void>.delayed(Duration.zero);

      expect(
        (await container
            .read(deviceBindingRepositoryProvider)
            .getByLogicalDeviceId(logicalDeviceId!))?.capabilityVersion,
        1,
      );
      expect(products.records, hasLength(1));
      expect(products.records.single.product, OmaoProductId.omaoOne);
      expect(products.records.single.lastDeviceId, 'one-device');
      expect(products.records.single.lastDeviceName, 'OMAO-ONE');
      expect(container.read(controllerProductHistoryReadRefreshProvider), 1);
      expect(
        container.read(controllerConnectionFlowProvider).connectedProduct,
        OmaoProductId.omaoOne,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .productPageFocusIntent
            ?.product,
        OmaoProductId.omaoOne,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .productPageFocusIntent
            ?.successToken,
        1,
      );

      container
          .read(sessionLifecycleProvider)
          .beginTermination(SessionTerminationReason.userLogout);

      expect(
        container.read(controllerConnectionFlowProvider).productPageFocusIntent,
        isNull,
      );
    },
  );

  test(
    'device.product-history.connection.records-confirmed-mio-product',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(
          profileId: OmaoMioBleProfileConfiguration.profileId,
        ),
        (manager) => manager.dispose(),
      );
      final products = _RecordingDeviceProductHistoryRepository();
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _NoopDeviceHistoryRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(products),
          oneControllerStateNotifierProvider.overrideWith(
            _FixedControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'mio-device', name: 'OMAO MIO', rssi: -40),
      );
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(
        _publicCandidate(container, candidate.device.name),
      );
      final logicalDeviceId =
          container
              .read(deviceConnectionRuntimeCatalogProvider)
              .devices
              .single
              .logicalDeviceId;
      expect(logicalDeviceId, isNotNull);
      await Future<void>.delayed(Duration.zero);

      expect(products.records, hasLength(1));
      expect(products.records.single.product, OmaoProductId.omaoMio);
      expect(
        (await container
            .read(deviceBindingRepositoryProvider)
            .getByLogicalDeviceId(logicalDeviceId!))?.capabilityVersion,
        1,
      );
      expect(products.records.single.lastDeviceId, 'mio-device');
      expect(container.read(controllerProductHistoryReadRefreshProvider), 1);
      expect(
        container.read(controllerConnectionFlowProvider).connectedProduct,
        OmaoProductId.omaoMio,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .productPageFocusIntent
            ?.product,
        OmaoProductId.omaoMio,
      );
      expect(
        container
            .read(controllerConnectionFlowProvider)
            .productPageFocusIntent
            ?.successToken,
        1,
      );
    },
  );

  test(
    'controller.connection.completion-waits-for-runtime-product-before-focusing',
    () async {
      final operation = StateProvider<DeviceConnectionOperationState>(
        (ref) => const DeviceConnectionIdle(),
      );
      final runtimeCatalog = StateProvider<DeviceConnectionRuntimeCatalog>(
        (ref) => const _StaticRuntimeCatalog(<DeviceRuntimeSnapshot>[]),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          deviceConnectionOperationStateProvider.overrideWith(
            (ref) => ref.watch(operation),
          ),
          deviceConnectionRuntimeCatalogProvider.overrideWith(
            (ref) => ref.watch(runtimeCatalog),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      container.read(controllerConnectionFlowProvider);

      container
          .read(operation.notifier)
          .state = const DeviceConnectionCompleted('mio-device');
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).productPageFocusIntent,
        isNull,
      );

      container.read(runtimeCatalog.notifier).state = _StaticRuntimeCatalog(
        <DeviceRuntimeSnapshot>[
          _runtimeSnapshot('mio-device', OmaoProductId.omaoMio),
        ],
      );
      await Future<void>.delayed(Duration.zero);

      final state = container.read(controllerConnectionFlowProvider);
      expect(state.connectedProduct, OmaoProductId.omaoMio);
      expect(state.productPageFocusIntent?.product, OmaoProductId.omaoMio);
      expect(state.productPageFocusIntent?.successToken, 1);
    },
  );

  test(
    'controller.connection.reconnect-same-device-publishes-new-focus-token',
    () async {
      final operation = StateProvider<DeviceConnectionOperationState>(
        (ref) => const DeviceConnectionIdle(),
      );
      final runtimeCatalog = StateProvider<DeviceConnectionRuntimeCatalog>(
        (ref) => _StaticRuntimeCatalog(<DeviceRuntimeSnapshot>[
          _runtimeSnapshot('one-device', OmaoProductId.omaoOne),
        ]),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          deviceConnectionOperationStateProvider.overrideWith(
            (ref) => ref.watch(operation),
          ),
          deviceConnectionRuntimeCatalogProvider.overrideWith(
            (ref) => ref.watch(runtimeCatalog),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      final flow = container.read(controllerConnectionFlowProvider.notifier);

      container
          .read(operation.notifier)
          .state = const DeviceConnectionCompleted('one-device');
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(controllerConnectionFlowProvider).productPageFocusIntent,
        isA<ControllerProductPageFocusIntent>().having(
          (intent) => intent.successToken,
          'successToken',
          1,
        ),
      );

      flow.consumeProductPageFocusIntent(1);
      container.read(operation.notifier).state = const DeviceConnectionIdle();
      await Future<void>.delayed(Duration.zero);
      container
          .read(operation.notifier)
          .state = const DeviceConnectionCompleted('one-device');
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).productPageFocusIntent,
        isA<ControllerProductPageFocusIntent>()
            .having(
              (intent) => intent.product,
              'product',
              OmaoProductId.omaoOne,
            )
            .having((intent) => intent.successToken, 'successToken', 2),
      );
    },
  );

  test(
    'controller.connection.product-intent.rejects-mismatched-profile',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          discoveryProfileId: OmaoMioBleProfileConfiguration.profileId,
        ),
        (manager) => manager.dispose(),
      );
      final products = _RecordingDeviceProductHistoryRepository();
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _NoopDeviceHistoryRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(products),
          oneControllerStateNotifierProvider.overrideWith(
            _FixedControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'one-device', name: 'OMAO-ONE', rssi: -40),
        candidateProducts: <OmaoProductId>{OmaoProductId.omaoMio},
      );
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      await flow.startScan(targetProduct: OmaoProductId.omaoMio);
      await manager.waitForDiscoverySubscription();
      final startedScan = container.read(controllerConnectionFlowProvider);
      expect(
        startedScan
            .productView(
              OmaoProductId.omaoMio,
              container.read(deviceConnectionRuntimeCatalogProvider),
            )
            .connectionStatus,
        DeviceConnectionStatus.connecting,
      );
      expect(
        startedScan
            .productView(
              OmaoProductId.omaoOne,
              container.read(deviceConnectionRuntimeCatalogProvider),
            )
            .connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(
        _publicCandidate(container, candidate.device.name),
      );

      final state = container.read(controllerConnectionFlowProvider);
      expect(state.connectionStatus, DeviceConnectionStatus.disconnected);
      expect(state.connectedProduct, isNull);
      expect(state.operationProduct, isNull);
      expect(state.errorMessage, '搜索到的设备与当前产品不匹配，请重新选择');
      expect(products.records, isEmpty);
      expect(manager.disconnectAndScanEvents, contains('disconnect'));
    },
  );

  test(
    'device.product-history.connection.failure-keeps-confirmed-connection-and-refreshes',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
        (manager) => manager.dispose(),
      );
      final products = _RecordingDeviceProductHistoryRepository(
        recordError: StateError('history persistence failed'),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
          bleDeviceDiscoveryProvider.overrideWithValue(
            manager.discoveryService,
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          deviceBindingRepositoryProvider.overrideWithValue(
            DeviceBindingRepositoryImpl(database.db.userDao),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _NoopDeviceHistoryRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(products),
          oneControllerStateNotifierProvider.overrideWith(
            _FixedControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'one-device', name: 'OMAO-ONE', rssi: -40),
      );
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      await flow.startScan();
      await manager.waitForDiscoverySubscription();
      manager.emitScanResult(<BleDeviceCandidate>[
        candidate,
        _selectionCompanion(candidate),
      ]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(
        _publicCandidate(container, candidate.device.name),
      );

      expect(products.records, isEmpty);
      expect(container.read(controllerProductHistoryReadRefreshProvider), 1);
      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.connected,
      );
      expect(
        container.read(controllerConnectionFlowProvider).errorMessage,
        isNull,
      );
    },
  );

  test('device.product-history.connection.skips-unknown-profile', () async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final manager = resources.own(
      _RecordingBleConnectionManager(profileId: 'unknown.flow.profile'),
      (manager) => manager.dispose(),
    );
    final products = _RecordingDeviceProductHistoryRepository();
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    final container = resources.providerContainer(
      overrides: [
        bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
        bleDeviceDiscoveryProvider.overrideWithValue(manager.discoveryService),
        controllerRepositoryProvider.overrideWithValue(repository),
        deviceBindingRepositoryProvider.overrideWithValue(
          DeviceBindingRepositoryImpl(database.db.userDao),
        ),
        deviceHistoryRepositoryProvider.overrideWithValue(
          _NoopDeviceHistoryRepository(),
        ),
        deviceProductHistoryRepositoryProvider.overrideWithValue(products),
        oneControllerStateNotifierProvider.overrideWith(
          _FixedControllerStateNotifier.new,
        ),
      ],
    );
    addTearDown(resources.dispose);

    container.read(sessionLifecycleProvider).beginSession('controller-user');
    const candidate = BleDeviceCandidate(
      device: BleDevice(id: 'unknown-device', name: 'OMAO Test', rssi: -40),
    );
    final flow = container.read(controllerConnectionFlowProvider.notifier);
    await flow.startScan();
    await manager.waitForDiscoverySubscription();
    manager.emitScanResult(<BleDeviceCandidate>[
      candidate,
      _selectionCompanion(candidate),
    ]);
    await Future<void>.delayed(Duration.zero);
    await flow.connectCandidate(
      _publicCandidate(container, candidate.device.name),
    );
    expect(products.records, isEmpty);
  });

  test('device.product-history.connection.skips-failed-profile', () async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final manager = resources.own(
      _RecordingBleConnectionManager()
        ..nextConnectionFailure = BleConnectionFailureReason.linkFailed,
      (manager) => manager.dispose(),
    );
    final products = _RecordingDeviceProductHistoryRepository();
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    final container = resources.providerContainer(
      overrides: [
        bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
        bleDeviceDiscoveryProvider.overrideWithValue(manager.discoveryService),
        controllerRepositoryProvider.overrideWithValue(repository),
        deviceBindingRepositoryProvider.overrideWithValue(
          DeviceBindingRepositoryImpl(database.db.userDao),
        ),
        deviceHistoryRepositoryProvider.overrideWithValue(
          _NoopDeviceHistoryRepository(),
        ),
        deviceProductHistoryRepositoryProvider.overrideWithValue(products),
        oneControllerStateNotifierProvider.overrideWith(
          _FixedControllerStateNotifier.new,
        ),
      ],
    );
    addTearDown(resources.dispose);

    container.read(sessionLifecycleProvider).beginSession('controller-user');
    const candidate = BleDeviceCandidate(
      device: BleDevice(id: 'failed-device', name: 'OMAO Test', rssi: -40),
    );
    final flow = container.read(controllerConnectionFlowProvider.notifier);
    await flow.startScan();
    await manager.waitForDiscoverySubscription();
    manager.emitScanResult(<BleDeviceCandidate>[
      candidate,
      _selectionCompanion(candidate),
    ]);
    await Future<void>.delayed(Duration.zero);
    await flow.connectCandidate(
      _publicCandidate(container, candidate.device.name),
    );
    expect(products.records, isEmpty);
  });
}

BleManagedConnection _managedConnection({
  required String logicalDeviceId,
  required String platformDeviceId,
  required String displayName,
  required int batteryLevel,
  BleConnectionState state = BleConnectionState.ready,
  bool isOutputAvailable = true,
  String profileId = OmaoOneBleProfileConfiguration.profileId,
}) => BleManagedConnection(
  logicalDeviceId: logicalDeviceId,
  platformDeviceId: platformDeviceId,
  identityType: BleLogicalDeviceIdentityType.platformDeviceId,
  connectionSessionId: 1,
  state: state,
  displayName: displayName,
  isOutputAvailable: isOutputAvailable,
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

class _BlockingDeviceBindingRepository extends DeviceBindingRepositoryImpl {
  _BlockingDeviceBindingRepository(super.userDao);

  final bindingWriteCompleted = Completer<void>();
  final _bindingWriteRelease = Completer<void>();
  var _shouldBlockNextWrite = false;

  @override
  Future<device_binding.BindingWriteReceipt> saveResolved(
    device_binding.DeviceBinding binding,
  ) async {
    final receipt = await super.saveResolved(binding);
    if (!_shouldBlockNextWrite) return receipt;
    _shouldBlockNextWrite = false;
    bindingWriteCompleted.complete();
    await _bindingWriteRelease.future;
    return receipt;
  }

  void blockNextBindingWrite() {
    _shouldBlockNextWrite = true;
  }

  void releaseBindingWrite() {
    if (!_bindingWriteRelease.isCompleted) {
      _bindingWriteRelease.complete();
    }
  }
}

class _SnapshotRegistry extends BleConnectionRegistry {
  _SnapshotRegistry()
    : super(
        discoveryService: _RecordingDiscovery(onStop: () {}),
        managerFactory: _unusedManagerFactory,
        identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
      );

  final _connections = StreamController<List<BleManagedConnection>>.broadcast();
  final lifecycleOperations = <String>[];
  List<BleManagedConnection> _snapshot = const <BleManagedConnection>[];

  @override
  Stream<List<BleManagedConnection>> watchConnections() async* {
    yield List<BleManagedConnection>.unmodifiable(_snapshot);
    yield* _connections.stream;
  }

  @override
  BleManagedConnection? connectionOf(String logicalDeviceId) =>
      _snapshot
          .where((connection) => connection.logicalDeviceId == logicalDeviceId)
          .firstOrNull;

  @override
  Future<void> requestDisconnect(
    String logicalDeviceId, {
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
    int? expectedConnectionSessionId,
  }) async {
    lifecycleOperations.add('disconnect:$logicalDeviceId');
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

Future<
  ({
    ProviderContainer container,
    _RecordingBleConnectionManager manager,
    _RecordingDeviceHistoryRepository history,
    String logicalDeviceId,
    String deviceName,
  })
>
_connectRecordedDevice(
  TestResources resources, {
  Map<String, dynamic> deviceInfo = const {},
}) async {
  final database = resources.own(
    TestDatabase(),
    (database) => database.close(),
  );
  final manager = resources.own(
    _RecordingBleConnectionManager(deviceInfo: deviceInfo),
    (manager) => manager.dispose(),
  );
  final history = _RecordingDeviceHistoryRepository();
  final repository = ControllerRepositoryImpl(
    database.controllerDaoFor(),
    database.db.userDao,
  );
  final container = resources.providerContainer(
    overrides: [
      bleRegistryManagerFactoryProvider.overrideWithValue(() => manager),
      bleDeviceDiscoveryProvider.overrideWithValue(
        manager.discoveryService,
      ),
      controllerRepositoryProvider.overrideWithValue(repository),
      deviceBindingRepositoryProvider.overrideWithValue(
        DeviceBindingRepositoryImpl(database.db.userDao),
      ),
      deviceHistoryRepositoryProvider.overrideWithValue(history),
      userStorageNotifierProvider.overrideWith(_LoadingUserStorage.new),
    ],
  );
  container.read(sessionLifecycleProvider).beginSession('controller-user');
  const candidate = BleDeviceCandidate(
    device: BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40),
  );
  final flow = container.read(controllerConnectionFlowProvider.notifier);
  await flow.startScan();
  await manager.waitForDiscoverySubscription();
  manager.emitScanResult(<BleDeviceCandidate>[
    candidate,
    _selectionCompanion(candidate),
  ]);
  await Future<void>.delayed(Duration.zero);
  await flow.connectCandidate(
    _publicCandidate(container, candidate.device.name),
  );
  final logicalDeviceId =
      container
          .read(deviceConnectionRuntimeCatalogProvider)
          .devices
          .single
          .logicalDeviceId;
  await Future<void>.delayed(Duration.zero);
  return (
    container: container,
    manager: manager,
    history: history,
    logicalDeviceId: logicalDeviceId,
    deviceName: candidate.device.name,
  );
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  _RecordingBleConnectionManager({
    this.profileId = OmaoOneBleProfileConfiguration.profileId,
    String? discoveryProfileId,
    Map<String, dynamic> deviceInfo = const {},
  }) : discoveryProfileId = discoveryProfileId ?? profileId,
       _deviceInfoSnapshot = Map<String, dynamic>.from(deviceInfo);

  final String profileId;
  final String discoveryProfileId;
  final _connectionStates = StreamController<BleConnectionState>.broadcast();
  final _deviceInfo = StreamController<Map<String, dynamic>>.broadcast();
  Map<String, dynamic> _deviceInfoSnapshot;
  late final _RecordingDiscovery _discovery = _RecordingDiscovery(
    onStop: () => disconnectAndScanEvents.add('stopScan'),
  );
  late final BleDeviceProfile _profile = ConfiguredBleDeviceProfile(
    configuration: BleDeviceProfileConfig(
      id: profileId,
      modelName: 'Test flow profile',
      signalEndpoints: const BleSignalEndpoints(
        serviceUuid: 'test-service',
        writeCharacteristicUuid: 'test-characteristic',
      ),
      matchRule: BleDeviceMatchRule(deviceNames: <String>['OMAO Test']),
    ),
    signalFrameEncoder: const _TestFrameEncoder(),
  );
  late final BleDeviceProfile _discoveryProfile = ConfiguredBleDeviceProfile(
    configuration: BleDeviceProfileConfig(
      id: discoveryProfileId,
      modelName: 'Test discovery profile',
      signalEndpoints: const BleSignalEndpoints(
        serviceUuid: 'test-service',
        writeCharacteristicUuid: 'test-characteristic',
      ),
      matchRule: BleDeviceMatchRule(deviceNames: <String>['OMAO Test']),
    ),
    signalFrameEncoder: const _TestFrameEncoder(),
  );
  Completer<BleDeviceProfile>? _connectBlocker;
  final connectStarted = Completer<void>();
  var discoverDevicesCalls = 0;
  var connectCandidateCalls = 0;
  BleDeviceCandidate? lastConnectedCandidate;
  BleConnectionRequest? lastConnectionRequest;
  BleConnectionFailureReason? nextConnectionFailure;
  final List<String> disconnectAndScanEvents = <String>[];
  BleDeviceProfile? _activeProfile;
  BleRecoveryCandidateLocator? _recoveryCandidateLocator;
  BleDiscoveredDevice? _lastDiscoveredDevice;
  var _sessionId = 0;
  var _connectionState = BleConnectionState.disconnected;
  var _hasConnectionIntent = false;
  var _disposed = false;

  BleDeviceDiscovery get discoveryService => _discovery;

  @override
  BleDeviceProfile? get activeProfile => _activeProfile;

  @override
  int get connectionSessionId => _sessionId;

  @override
  BleConnectionState get connectionState => _connectionState;

  @override
  bool get hasConnectionIntent => _hasConnectionIntent;

  @override
  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStates.stream;

  @override
  Stream<Map<String, dynamic>> get deviceInfoStream => _deviceInfo.stream;

  @override
  Map<String, dynamic> get deviceInfoSnapshot =>
      Map<String, dynamic>.unmodifiable(_deviceInfoSnapshot);

  @override
  Future<BleDeviceProfile> connectDiscoveredDevice(
    BleDiscoveredDevice discoveredDevice, {
    required BleConnectionRequest request,
  }) async {
    connectCandidateCalls += 1;
    _lastDiscoveredDevice = discoveredDevice;
    lastConnectedCandidate = discoveredDevice.candidate;
    lastConnectionRequest = request;
    _hasConnectionIntent =
        request.reconnectPolicy == BleReconnectPolicy.whileRequestIsActive;
    connectStarted.complete();
    final blocker = _connectBlocker;
    if (blocker != null) return blocker.future;
    final failure = nextConnectionFailure;
    if (failure != null) {
      throw BleDeviceSessionException(
        'test failure',
        reason: _sessionFailureFor(failure),
      );
    }
    _activeProfile = _profile;
    _sessionId++;
    _connectionState = BleConnectionState.ready;
    return _activeProfile!;
  }

  @override
  void bindRecoveryCandidateLocator(BleRecoveryCandidateLocator locator) {
    _recoveryCandidateLocator = locator;
  }

  int get discoverySubscriptions => _discovery.subscriptionCount;

  Future<void> waitForSecondDiscoverySubscription() =>
      _discovery.secondSubscription;

  Future<BleDiscoveredDevice> locateRecoveryCandidate() async {
    final locator = _recoveryCandidateLocator;
    final expected = _lastDiscoveredDevice;
    if (locator == null || expected == null) {
      throw StateError('Recovery locator was not bound');
    }
    final recovered = await locator(expected);
    if (recovered == null) throw StateError('Recovery candidate not found');
    return recovered;
  }

  @override
  Future<void> requestDisconnect({
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
  }) async {
    _hasConnectionIntent = false;
    disconnectAndScanEvents.add('disconnect');
  }

  void emitScanResult(List<BleDeviceCandidate> devices) {
    discoverDevicesCalls++;
    _discovery.add(
      devices
          .map(
            (candidate) => BleDiscoveredDevice(
              device: candidate.device,
              advertisement: BleScanAdvertisement(
                deviceId: candidate.device.id,
                name: candidate.device.name,
                rssi: candidate.device.rssi,
              ),
              candidateProfiles: <BleDeviceProfile>[_discoveryProfile],
              candidateProducts: candidate.candidateProducts,
            ),
          )
          .toList(growable: false),
    );
  }

  Future<void> waitForDiscoverySubscription() => _discovery.firstSubscription;

  void emitConnectionState(BleConnectionState state) {
    if (_disposed) return;
    _connectionState = state;
    _connectionStates.add(state);
  }

  void emitDeviceInfo(Map<String, dynamic> info) {
    if (_disposed) return;
    _deviceInfoSnapshot = Map<String, dynamic>.from(info);
    _deviceInfo.add(info);
  }

  void blockConnect() {
    _connectBlocker = Completer<BleDeviceProfile>();
  }

  void failConnect(BleDeviceCandidate candidate) {
    _connectBlocker?.completeError(
      const BleDeviceSessionException(
        'link failed',
        reason: BleDeviceSessionFailureReason.linkFailed,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _discovery.dispose();
    await _connectionStates.close();
    await _deviceInfo.close();
  }
}

BleDeviceSessionFailureReason _sessionFailureFor(
  BleConnectionFailureReason reason,
) => switch (reason) {
  BleConnectionFailureReason.incompatibleDevice =>
    BleDeviceSessionFailureReason.incompatibleProfile,
  BleConnectionFailureReason.identityVerificationFailed =>
    BleDeviceSessionFailureReason.identityMismatch,
  BleConnectionFailureReason.ambiguousProfile =>
    BleDeviceSessionFailureReason.ambiguousProfile,
  BleConnectionFailureReason.gattDiscoveryFailed =>
    BleDeviceSessionFailureReason.gattDiscoveryFailed,
  BleConnectionFailureReason.linkFailed =>
    BleDeviceSessionFailureReason.linkFailed,
  BleConnectionFailureReason.cancelled =>
    BleDeviceSessionFailureReason.cancelled,
  _ => BleDeviceSessionFailureReason.operationFailed,
};

class _RecordingDiscovery implements BleDeviceDiscovery {
  _RecordingDiscovery({required this.onStop})
    : _devices = StreamController<List<BleDiscoveredDevice>>.broadcast();

  final void Function() onStop;
  final StreamController<List<BleDiscoveredDevice>> _devices;
  final _firstSubscription = Completer<void>();
  final _secondSubscription = Completer<void>();
  var subscriptionCount = 0;

  Future<void> get firstSubscription => _firstSubscription.future;
  Future<void> get secondSubscription => _secondSubscription.future;

  @override
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request) async* {
    subscriptionCount++;
    if (!_firstSubscription.isCompleted) _firstSubscription.complete();
    if (subscriptionCount >= 2 && !_secondSubscription.isCompleted) {
      _secondSubscription.complete();
    }
    yield* _devices.stream;
  }

  @override
  Future<void> stop() async => onStop();

  void add(List<BleDiscoveredDevice> devices) => _devices.add(devices);

  void dispose() => _devices.close();
}

class _TestFrameEncoder implements BleSignalFrameEncoder {
  const _TestFrameEncoder();

  @override
  Uint8List encode(DeviceSignal signal) => Uint8List(0);
}

class _ProviderCreationObserver extends ProviderObserver {
  final created = <ProviderBase<Object?>>[];

  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) {
    created.add(provider);
  }
}

class _FixedControllerStateNotifier extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() => const OneControllerUiState();
}

class _LoadingUserStorage extends UserStorageNotifier {
  @override
  AsyncValue<UserStorageService> build() => const AsyncLoading();
}

class _NoopDeviceHistoryRepository implements DeviceHistoryRepository {
  @override
  Future<List<DeviceHistoryRecord>> fetchMyDevices() async =>
      const <DeviceHistoryRecord>[];

  @override
  Future<bool> hasEverConnected() async => false;

  @override
  Future<void> recordConnection({
    required String deviceSn,
    String? logicalDeviceId,
    String? platformDeviceId,
    String? deviceModel,
    String? brand,
  }) async {}
}

class _RecordingDeviceProductHistoryRepository
    implements DeviceProductHistoryRepository {
  _RecordingDeviceProductHistoryRepository({
    this.recordError,
    this.recordStarted,
    this.recordGate,
  });

  final Object? recordError;
  final Completer<void>? recordStarted;
  final Completer<void>? recordGate;
  final List<DeviceProductHistory> records = <DeviceProductHistory>[];

  @override
  Future<List<DeviceProductHistory>> getConnectedProductHistories() async =>
      List.unmodifiable(records);

  @override
  Future<void> recordProductConnected({
    required OmaoProductId product,
    required DateTime connectedAt,
    String? deviceId,
    String? deviceName,
  }) async {
    if (recordError != null) throw recordError!;
    recordStarted?.complete();
    await recordGate?.future;
    records.add(
      DeviceProductHistory(
        product: product,
        firstConnectedAt: connectedAt,
        lastConnectedAt: connectedAt,
        lastDeviceId: deviceId,
        lastDeviceName: deviceName,
      ),
    );
  }
}

class _RecordingDeviceHistoryRepository implements DeviceHistoryRepository {
  final records = <_ConnectionRecord>[];

  @override
  Future<List<DeviceHistoryRecord>> fetchMyDevices() async =>
      const <DeviceHistoryRecord>[];

  @override
  Future<bool> hasEverConnected() async => false;

  @override
  Future<void> recordConnection({
    required String deviceSn,
    String? logicalDeviceId,
    String? platformDeviceId,
    String? deviceModel,
    String? brand,
  }) async {
    records.add(
      _ConnectionRecord(
        deviceSn: deviceSn,
        logicalDeviceId: logicalDeviceId,
        platformDeviceId: platformDeviceId,
        deviceModel: deviceModel,
      ),
    );
  }
}

class _ConnectionRecord {
  const _ConnectionRecord({
    required this.deviceSn,
    required this.logicalDeviceId,
    required this.platformDeviceId,
    required this.deviceModel,
  });

  final String deviceSn;
  final String? logicalDeviceId;
  final String? platformDeviceId;
  final String? deviceModel;

  @override
  bool operator ==(Object other) =>
      other is _ConnectionRecord &&
      other.deviceSn == deviceSn &&
      other.logicalDeviceId == logicalDeviceId &&
      other.platformDeviceId == platformDeviceId &&
      other.deviceModel == deviceModel;

  @override
  int get hashCode =>
      Object.hash(deviceSn, logicalDeviceId, platformDeviceId, deviceModel);
}

class _StaticRuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  const _StaticRuntimeCatalog(this.devices);

  @override
  final List<DeviceRuntimeSnapshot> devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices =>
      List<DeviceRuntimeSnapshot>.unmodifiable(
        devices.where(
          (device) =>
              device.connectionState == DeviceConnectionState.ready &&
              device.isOutputAvailable,
        ),
      );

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

DeviceRuntimeSnapshot _runtimeSnapshot(
  String logicalDeviceId,
  OmaoProductId product,
) => DeviceRuntimeSnapshot(
  logicalDeviceId: logicalDeviceId,
  connectionSessionId: 1,
  connectionState: DeviceConnectionState.ready,
  displayName: logicalDeviceId,
  isOutputAvailable: true,
  product: product,
);
