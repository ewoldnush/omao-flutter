import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/api_endpoints.dart';
import 'package:omao_app/core/platform/background_device_control_bridge.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/models/controller_catalog_initialization_result.dart';
import 'package:omao_app/features/controller/application/providers/background_device_control_providers.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/services/waveform_usage_log_service.dart';
import 'package:omao_app/features/controller/application/services/controller_configuration_repair_coordinator.dart';
import 'package:omao_app/features/controller/application/services/controller_configuration_reset_coordinator.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_snapshot_validator.dart';
import 'package:omao_app/features/controller/controller_assets.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/data/bundled_official_catalog_source.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/models/waveform_config_snapshot.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_product_page.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/edit_waveforms_main_screen.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_strength_slider.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/control/device_control_providers.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/shared/widgets/omao_app_bar.dart';
import 'package:omao_app/shared/widgets/omao_back_button.dart';
import 'package:omao_app/shared/widgets/omao_primary_button.dart';

import '../../../support/test_database.dart';
import '../../../support/fake_user_storage.dart';
import '../../../support/test_resources.dart';

void main() {
  testWidgets('controller.background.mio-target.blocks-overlay', (
    tester,
  ) async {
    final resources = TestResources();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await resources.dispose();
    });
    final bridge = _RecordingBackgroundDeviceControlBridge();
    final mio = _pickerConnection(
      logicalDeviceId: 'mio',
      displayName: 'MIO',
      batteryLevel: 50,
      profileId: OmaoMioBleProfileConfiguration.profileId,
    );
    late _MutableDeviceConnectionStore store;
    final container = resources.providerContainer(
      overrides: [
        deviceConnectionStoreProvider.overrideWith(
          () =>
              store = _MutableDeviceConnectionStore(
                DeviceConnectionStoreState(
                  devicesByLogicalDeviceId: {
                    'mio': DeviceConnectionViewState.fromManagedConnection(mio),
                  },
                  selectedLogicalDeviceId: 'mio',
                ),
              ),
        ),
        backgroundDeviceControlBridgeProvider.overrideWithValue(bridge),
        isAndroidBackgroundControlPlatformProvider.overrideWithValue(true),
        oneControllerStateNotifierProvider.overrideWith(
          _IdleControllerStateNotifier.new,
        ),
      ],
    );
    container.read(sessionLifecycleProvider).beginSession('user');
    final background = container.read(backgroundDeviceControlProvider.notifier);
    background.activateSessionControl();
    expect(await background.tryEnableSwitch(), isFalse);
    expect(container.read(backgroundDeviceControlProvider).isSwitchOn, isFalse);

    store.update(_readyDeviceConnectionStoreState());
    expect(await background.tryEnableSwitch(), isTrue);
    expect(container.read(backgroundDeviceControlProvider).isSwitchOn, isTrue);
    store.update(
      DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {
          'mio': DeviceConnectionViewState.fromManagedConnection(mio),
        },
        selectedLogicalDeviceId: 'mio',
      ),
    );
    await tester.pump();
    expect(container.read(backgroundDeviceControlProvider).isSwitchOn, isFalse);
    expect(bridge.hideCalls, greaterThan(0));
  });

  testWidgets(
    'controller.screen.internal-app-bar-keeps-background-fullscreen',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(_TestBleConnectionManager(), (manager) {
        manager.dispose();
      });
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (arbitrator) => arbitrator.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (player) => player.dispose(),
      );
      final apiClient = _NoRemoteConfigApiClient();
      final bridge = _RecordingBackgroundDeviceControlBridge();
      final container = resources.providerContainer(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () => _MutableControllerConnectionFlow(
              const ControllerConnectionFlowState(
                deviceName: '布局测试设备',
                batteryLevel: 80,
                connectionStatus: DeviceConnectionStatus.connected,
                connectedProduct: OmaoProductId.omaoOne,
              ),
            ),
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const <FavoriteSlot>[],
          ),
          apiClientProvider.overrideWithValue(apiClient),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: apiClient,
              bleConnectionManager: manager,
            ),
          ),
          backgroundDeviceControlBridgeProvider.overrideWithValue(bridge),
          isAndroidBackgroundControlPlatformProvider.overrideWithValue(true),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _ControllerProductPageHost()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('控制'), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.screen.back'),
        findsOneWidget,
      );
      expect(tester.getSize(find.byType(AppBar)).height, 56);
      expect(tester.getSize(find.byType(OmaoBackButton)), const Size(40, 40));
      expect(tester.getTopLeft(find.byType(OmaoBackButton)).dx, 20);
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
        Colors.transparent,
      );
      expect(find.byType(OmaoAppBar), findsOneWidget);
      expect(find.text('布局测试设备'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('controller.product-page.composes-scrollable-product-content', (
    tester,
  ) async {
    final resources = TestResources();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await resources.dispose();
    });
    final fixture = _createControllerProductPageFixture(
      resources,
      overrides: [_catalogAlreadyInitializedOverride()],
    );

    await _pumpControllerProductPage(tester, fixture.container);

    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.content.one.scroll'),
      findsOneWidget,
    );
    expect(find.text('初始化测试设备'), findsOneWidget);
  });

  testWidgets('controller.product-page.mio-composes-single-motor-content', (
    tester,
  ) async {
    final resources = TestResources();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await resources.dispose();
    });
    final fixture = _createControllerProductPageFixture(
      resources,
      overrides: [_catalogAlreadyInitializedOverride()],
      connectedProduct: OmaoProductId.omaoMio,
    );

    await _pumpControllerProductPage(
      tester,
      fixture.container,
      product: ControllerProduct.omaoMio,
    );

    expect(
      find.bySemanticsIdentifier('controller.motor-card.mio-vibration'),
      findsOneWidget,
    );
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.content.mio.scroll'),
      findsOneWidget,
    );
    expect(find.text('初始化测试设备'), findsOneWidget);
    expect(find.text('MIO 单电机设置'), findsOneWidget);
    expect(find.text('OMAO-MIO 单电机控制器'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.motor-card.one-swing'),
      findsNothing,
    );
    expect(
      find.bySemanticsIdentifier('controller.motor-card.one-vibration'),
      findsNothing,
    );
    expect(find.text('请将 MIO 设为当前控制设备'), findsOneWidget);
  });

  testWidgets('controller.product-page.mio-controls-update-mio-state', (
    tester,
  ) async {
    final resources = TestResources();
    addTearDown(resources.dispose);
    final mio = _pickerConnection(
      logicalDeviceId: 'mio',
      displayName: 'MIO',
      batteryLevel: 80,
      profileId: OmaoMioBleProfileConfiguration.profileId,
    );
    final fixture = _createControllerProductPageFixture(
      resources,
      overrides: [_catalogAlreadyInitializedOverride()],
      connectedProduct: OmaoProductId.omaoMio,
      deviceStoreState: DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {
          'mio': DeviceConnectionViewState.fromManagedConnection(mio),
        },
        selectedLogicalDeviceId: 'mio',
      ),
    );

    await _pumpControllerProductPage(
      tester,
      fixture.container,
      product: ControllerProduct.omaoMio,
    );

    await tester.tap(find.text('律动吮吸'));
    expect(
      fixture.container
          .read(mioControllerStateNotifierProvider)
          .selectedPresetId,
      'mio.suction.rhythm',
    );
    await tester.drag(
      find.byType(ControllerStrengthSlider),
      const Offset(100, 0),
    );
    expect(
      fixture.container.read(mioControllerStateNotifierProvider).intensity,
      greaterThan(0),
    );
  });

  testWidgets('controller.product-page.mio-hides-one-connection-state', (
    tester,
  ) async {
    final resources = TestResources();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await resources.dispose();
    });
    final fixture = _createControllerProductPageFixture(
      resources,
      overrides: [_catalogAlreadyInitializedOverride()],
    );

    await _pumpControllerProductPage(
      tester,
      fixture.container,
      product: ControllerProduct.omaoMio,
    );

    expect(find.text('初始化测试设备'), findsNothing);
    expect(find.text('OMAO'), findsOneWidget);
  });

  testWidgets(
    'controller.connection.current-device-picker.selects-page-target-without-registry-action',
    (tester) async {
      final resources = TestResources();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      late _MutableControllerConnectionFlow flow;
      final fixture = _createControllerProductPageFixture(
        resources,
        overrides: [_catalogAlreadyInitializedOverride()],
        connectionFlowState: ControllerConnectionFlowState(
          deviceName: '设备一',
          batteryLevel: 30,
          connectionStatus: DeviceConnectionStatus.connected,
          connectedProduct: OmaoProductId.omaoOne,
          selectedLogicalDeviceId: 'logical-one',
          managedConnections: <BleManagedConnection>[
            _pickerConnection(
              logicalDeviceId: 'logical-one',
              displayName: '设备一',
              batteryLevel: 30,
            ),
            _pickerConnection(
              logicalDeviceId: 'logical-two',
              displayName: '设备二',
              batteryLevel: 80,
            ),
          ],
        ),
      );
      flow =
          fixture.container.read(controllerConnectionFlowProvider.notifier)
              as _MutableControllerConnectionFlow;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });

      await _pumpControllerProductPage(tester, fixture.container);
      await tester.tap(
        find.bySemanticsIdentifier('controller.connection.device-selector'),
      );
      await tester.pumpAndSettle();

      expect(find.text('选择当前操作设备'), findsOneWidget);
      await tester.tap(
        find.bySemanticsIdentifier(
          'controller.connection.device-option.logical-two',
        ),
      );
      await tester.pumpAndSettle();

      expect(flow.state.selectedLogicalDeviceId, 'logical-two');
      expect(flow.state.deviceName, '设备二');
      expect(flow.state.batteryLevel, 80);
    },
  );

  testWidgets(
    'controller.connection.flow-disconnect-stops-output-and-keeps-background-control',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(_TestBleConnectionManager(), (manager) {
        manager.dispose();
      });
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (arbitrator) => arbitrator.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (player) => player.dispose(),
      );
      final apiClient = _NoRemoteConfigApiClient();
      late _MutableControllerConnectionFlow flow;
      late _MutableDeviceConnectionStore connectionStore;
      final bridge = _RecordingBackgroundDeviceControlBridge();
      final container = resources.providerContainer(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () =>
                flow = _MutableControllerConnectionFlow(
                  const ControllerConnectionFlowState(
                    deviceName: 'Flow device',
                    batteryLevel: 88,
                    connectionStatus: DeviceConnectionStatus.connected,
                    connectedProduct: OmaoProductId.omaoOne,
                  ),
                ),
          ),
          deviceConnectionStoreProvider.overrideWith(
            () =>
                connectionStore = _MutableDeviceConnectionStore(
                  _readyDeviceConnectionStoreState(),
                ),
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const <FavoriteSlot>[],
          ),
          apiClientProvider.overrideWithValue(apiClient),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: apiClient,
              bleConnectionManager: manager,
            ),
          ),
          backgroundDeviceControlBridgeProvider.overrideWithValue(bridge),
          isAndroidBackgroundControlPlatformProvider.overrideWithValue(true),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });
      expect(
        container
            .read(deviceConnectionStoreProvider)
            .activeDeviceForProduct(OmaoProductId.omaoOne)
            ?.displayName,
        'Flow device',
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          // This case owns the product page's connection projection and
          // disconnect side effects. Keep the fixture at that boundary: the
          // surrounding PageView has a second, offstage page and is covered
          // by ControllerScreen tests below.
          child: const MaterialApp(home: ControllerProductPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Flow device'), findsOneWidget);
      expect(find.text('88%'), findsOneWidget);
      final status = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.identifier == 'controller.connection.status',
      );
      expect(status, findsOneWidget);
      expect(tester.getSemantics(status).label, '设备已连接');
      expect(find.text('断开连接'), findsOneWidget);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      final controller = container.read(
        oneControllerStateNotifierProvider.notifier,
      );
      controller
        ..setSwingIntensity(66)
        ..setVibrationIntensity(33);
      expect(player.isPlaying, isTrue);

      final background = container.read(
        backgroundDeviceControlProvider.notifier,
      );
      background.activateSessionControl();
      expect(await background.tryEnableSwitch(), isTrue);
      expect(
        container.read(backgroundDeviceControlProvider).isSwitchOn,
        isTrue,
      );
      final hideCallsBeforeDisconnect = bridge.hideCalls;

      flow.update(
        const ControllerConnectionFlowState(
          deviceName: 'Flow device',
          batteryLevel: 88,
          connectionStatus: DeviceConnectionStatus.disconnected,
        ),
      );
      connectionStore.update(DeviceConnectionStoreState());
      await tester.pump();

      expect(tester.getSemantics(status).label, '设备未连接');
      expect(find.text('连接'), findsOneWidget);
      for (final identifier in [
        'controller.motor-card.one-swing.strength',
        'controller.motor-card.one-vibration.strength',
      ]) {
        final strength = find.bySemanticsIdentifier(identifier);
        expect(strength, findsOneWidget);
        expect(
          // ignore: deprecated_member_use
          tester.getSemantics(strength).hasFlag(SemanticsFlag.isEnabled),
          isFalse,
        );
      }
      final controllerState = container.read(
        oneControllerStateNotifierProvider,
      );
      expect(controllerState.swingIntensity, 0);
      expect(controllerState.vibrationIntensity, 0);
      expect(player.isPlaying, isFalse);
      expect(
        container.read(backgroundDeviceControlProvider).isSwitchOn,
        isTrue,
      );
      expect(bridge.hideCalls, hideCallsBeforeDisconnect);
      expect(bridge.lastIsConnected, isFalse);
      // 离开控制页仍应按页面生命周期关闭悬浮框；在 widget 仍挂载时执行，
      // 避免测试框架卸载阶段再触发状态变更。
      await background.disableSwitch();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.screen.waveform-read-failure.first-failure-offers-read-retry',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(_TestBleConnectionManager(), (manager) {
        manager.dispose();
      });
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (arbitrator) => arbitrator.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (player) => player.dispose(),
      );
      final apiClient = _NoRemoteConfigApiClient();
      var waveformReads = 0;
      const waveform = Waveform(
        id: 401,
        waveformKey: 'custom:401',
        name: '重试后显示的摇摆波形',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      final container = resources.providerContainer(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () => _MutableControllerConnectionFlow(
              const ControllerConnectionFlowState(
                deviceName: '仍可连接的设备',
                batteryLevel: 66,
                connectionStatus: DeviceConnectionStatus.connected,
                connectedProduct: OmaoProductId.omaoOne,
              ),
            ),
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async {
            waveformReads++;
            if (waveformReads == 1) {
              throw StateError('simulated waveform storage failure');
            }
            return const [waveform];
          }),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const [
              FavoriteSlot(
                channel: WaveformChannel.swing,
                page: 0,
                index: 0,
                waveformId: 401,
              ),
            ],
          ),
          apiClientProvider.overrideWithValue(apiClient),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: apiClient,
              bleConnectionManager: manager,
            ),
          ),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _ControllerProductPageHost()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('仍可连接的设备'), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.connection.status'),
        findsOneWidget,
      );
      expect(find.text('控制器配置加载失败'), findsOneWidget);
      final retry = find.bySemanticsIdentifier(
        'controller.waveform-load.retry',
      );
      expect(retry, findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        findsNothing,
      );
      final retryButtonFinder = find.ancestor(
        of: retry,
        matching: find.byType(OmaoPrimaryButton),
      );
      expect(retryButtonFinder, findsOneWidget);
      final retryButton = tester.widget<OmaoPrimaryButton>(retryButtonFinder);
      expect(retryButton.label, '重新加载');
      expect(retryButton.enabled, isTrue);
      expect(retryButton.onTap, isNotNull);

      await tester.tap(retry);
      await tester.pumpAndSettle();

      expect(waveformReads, 2);
      expect(find.text('控制器配置加载失败'), findsNothing);
      expect(find.text(waveform.name), findsOneWidget);
    },
  );

  testWidgets(
    'controller.screen.waveform-read-failure.persistent-failure-offers-confirmed-reset',
    (tester) async {
      final resources = TestResources();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      final lifecycle = resources.own(
        SessionLifecycle(),
        (lifecycle) => lifecycle.dispose(),
      );
      lifecycle.beginSession('read-failure-reset-user');
      var waveformReads = 0;
      late _RecordingResetCoordinator resetCoordinator;
      final fixture = _createControllerProductPageFixture(
        resources,
        apiClient: _NeverCompletingConfigApiClient(),
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async {
            waveformReads++;
            throw StateError('persistent waveform read failure');
          }),
        ],
        databaseOverrides:
            (database) => [
              controllerConfigurationResetCoordinatorProvider.overrideWith((
                ref,
              ) {
                return resetCoordinator = _RecordingResetCoordinator(
                  repairCoordinator: ControllerConfigurationRepairCoordinator(
                    database.controllerDaoFor(),
                  ),
                  onReset:
                      (_) => ControllerConfigurationResetSuccess(
                        authoritySource: OfficialCatalogAuthoritySource.bundled,
                        authorityRevision: 1,
                        authorityHash: 'read-failure-cancel',
                        repairSummary: _emptyRepairSummary(),
                        readRefreshRevision: 1,
                      ),
                );
              }),
            ],
      );
      fixture.container.read(controllerConfigurationResetCoordinatorProvider);
      await _pumpControllerProductPage(tester, fixture.container);

      expect(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        findsNothing,
      );
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pumpAndSettle();

      expect(waveformReads, 2);
      expect(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        findsOneWidget,
      );
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
      );
      await tester.pumpAndSettle();

      expect(
        find.bySemanticsIdentifier('controller.waveform-reset.confirm'),
        findsOneWidget,
      );
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-reset.cancel'),
      );
      await tester.pumpAndSettle();
      expect(resetCoordinator.calls, 0);
    },
  );

  testWidgets(
    'controller.screen.favorite-slot-read-failure.persistent-failure-offers-confirmed-reset',
    (tester) async {
      final resources = TestResources();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      final lifecycle = resources.own(
        SessionLifecycle(),
        (lifecycle) => lifecycle.dispose(),
      );
      lifecycle.beginSession('slot-read-failure-reset-user');
      var slotReads = 0;
      final fixture = _createControllerProductPageFixture(
        resources,
        apiClient: _NeverCompletingConfigApiClient(),
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          _catalogAlreadyInitializedOverride(),
          favoriteSlotsProvider.overrideWith((ref) async {
            slotReads++;
            throw StateError('persistent favorite slot read failure');
          }),
        ],
      );
      await _pumpControllerProductPage(tester, fixture.container);

      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pumpAndSettle();

      expect(slotReads, 2);
      expect(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'controller.screen.favorite-slot-read-failure.first-failure-recovers-with-read-retry',
    (tester) async {
      final resources = TestResources();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      var slotReads = 0;
      const waveform = Waveform(
        id: 402,
        waveformKey: 'custom:402',
        name: '槽位重试后显示的摇摆波形',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      final fixture = _createControllerProductPageFixture(
        resources,
        apiClient: _NeverCompletingConfigApiClient(),
        overrides: [
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => const [waveform]),
          favoriteSlotsProvider.overrideWith((ref) async {
            slotReads++;
            if (slotReads == 1) {
              throw StateError('first favorite slot read failure');
            }
            return const [
              FavoriteSlot(
                channel: WaveformChannel.swing,
                page: 0,
                index: 0,
                waveformId: 402,
              ),
            ];
          }),
        ],
      );
      await _pumpControllerProductPage(tester, fixture.container);

      expect(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        findsNothing,
      );
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pumpAndSettle();

      expect(slotReads, 2);
      expect(find.text(waveform.name), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'controller.screen.waveform-read-failure.confirmed-reset-runs-coordinator-and-reinitializes',
    (tester) async {
      final resources = TestResources();
      SharedPreferences.setMockInitialValues({});
      final storageFixture = (await tester.runAsync(FakeUserStorage.create))!;
      final storage =
          (await tester.runAsync(
            () => storageFixture.open('read-reset-user'),
          ))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      var initializationAttempts = 0;
      late _RecordingResetCoordinator resetCoordinator;
      final fixture = _createControllerProductPageFixture(
        resources,
        apiClient: _NeverCompletingConfigApiClient(),
        overrides: [
          userStorageNotifierProvider.overrideWith(
            () => _ReadyUserStorageNotifier(storage),
          ),
          controllerCatalogInitializationProvider.overrideWith((ref) async {
            initializationAttempts++;
            return const ControllerCatalogInitializationSucceeded(
              authoritySource: OfficialCatalogAuthoritySource.bundled,
              authorityRevision: 1,
              authorityHash: 'read-failure-reset-success',
              readRefreshRevision: 1,
            );
          }),
          waveformsProvider.overrideWith((ref) async {
            throw StateError('persistent waveform read failure');
          }),
        ],
        databaseOverrides:
            (database) => [
              controllerConfigurationResetCoordinatorProvider.overrideWith((
                ref,
              ) {
                return resetCoordinator = _RecordingResetCoordinator(
                  repairCoordinator: ControllerConfigurationRepairCoordinator(
                    database.controllerDaoFor(),
                  ),
                  onReset:
                      (_) => ControllerConfigurationResetSuccess(
                        authoritySource: OfficialCatalogAuthoritySource.bundled,
                        authorityRevision: 1,
                        authorityHash: 'read-failure-reset-success',
                        repairSummary: _emptyRepairSummary(),
                        readRefreshRevision: 2,
                      ),
                );
              }),
            ],
      );
      fixture.container
          .read(sessionLifecycleProvider)
          .beginSession('read-reset-user');
      await _pumpControllerProductPage(tester, fixture.container);
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-reset.confirm'),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(resetCoordinator.calls, 1);
      expect(initializationAttempts, 2);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(storageFixture.dispose);
    },
  );

  testWidgets(
    'controller.screen.configuration-repair-failure.offers-reset-after-retry',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final lifecycle = resources.own(
        SessionLifecycle(),
        (lifecycle) => lifecycle.dispose(),
      );
      lifecycle.beginSession('reset-user');
      final manager = resources.own(_TestBleConnectionManager(), (manager) {
        manager.dispose();
      });
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (arbitrator) => arbitrator.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (player) => player.dispose(),
      );
      final apiClient = _DeferredConfigApiClient();
      addTearDown(() {
        apiClient.completeOutstanding();
        resources.dispose();
      });
      var initializationAttempts = 0;
      const resetWaveform = Waveform(
        id: 902,
        name: '重置后可显示的摇摆波形',
        channel: WaveformChannel.swing,
        kind: WaveformKind.official,
        isBuiltIn: true,
      );
      final container = resources.providerContainer(
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          controllerConnectionFlowProvider.overrideWith(
            () => _MutableControllerConnectionFlow(
              const ControllerConnectionFlowState(
                deviceName: '重置测试设备',
                batteryLevel: 80,
                connectionStatus: DeviceConnectionStatus.connected,
                connectedProduct: OmaoProductId.omaoOne,
              ),
            ),
          ),
          controllerRepositoryProvider.overrideWithValue(repository),
          controllerCatalogInitializationProvider.overrideWith((ref) async {
            initializationAttempts++;
            if (initializationAttempts < 3) {
              return ControllerCatalogInitializationFailed(
                code:
                    ControllerCatalogInitializationFailureCode
                        .configurationRepairFailed,
                phase:
                    ControllerCatalogInitializationPhase.repairingConfiguration,
              );
            }
            return const ControllerCatalogInitializationSucceeded(
              authoritySource: OfficialCatalogAuthoritySource.bundled,
              authorityRevision: 1,
              authorityHash: 'test-authority',
              readRefreshRevision: 0,
            );
          }),
          waveformsProvider.overrideWith((ref) async => const [resetWaveform]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const [
              FavoriteSlot(
                channel: WaveformChannel.swing,
                page: 0,
                index: 0,
                waveformId: 902,
              ),
            ],
          ),
          apiClientProvider.overrideWithValue(apiClient),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: apiClient,
              bleConnectionManager: manager,
              sessionLifecycle: lifecycle,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _ControllerProductPageHost()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('控制器配置修复失败'), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        findsNothing,
      );

      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pump();
      await tester.pump();
      expect(initializationAttempts, 2);
      expect(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'controller.screen.authority-initialization-failure.offers-retry-only',
    (tester) async {
      for (final code in [
        ControllerCatalogInitializationFailureCode.authorityUnavailable,
        ControllerCatalogInitializationFailureCode.invalidAuthority,
      ]) {
        final resources = TestResources();
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await resources.dispose();
        });
        var initializationAttempts = 0;
        final fixture = _createControllerProductPageFixture(
          resources,
          overrides: [
            controllerCatalogInitializationProvider.overrideWith((ref) async {
              initializationAttempts++;
              return ControllerCatalogInitializationFailed(
                code: code,
                phase: ControllerCatalogInitializationPhase.validatingAuthority,
              );
            }),
          ],
        );
        await _pumpControllerProductPage(tester, fixture.container);

        expect(find.text('控制器官方目录暂不可用'), findsOneWidget);
        expect(
          find.bySemanticsIdentifier('controller.waveform-load.retry'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
          findsNothing,
        );

        final beforeRetry = initializationAttempts;
        await tester.tap(
          find.bySemanticsIdentifier('controller.waveform-load.retry'),
        );
        await tester.pumpAndSettle();
        expect(initializationAttempts, greaterThan(beforeRetry));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );

  testWidgets(
    'controller.screen.storage-initialization-failure.shows-storage-recovery-only',
    (tester) async {
      final results = <AsyncValue<ControllerCatalogInitializationResult>>[
        AsyncData(
          ControllerCatalogInitializationFailed(
            code:
                ControllerCatalogInitializationFailureCode
                    .userStorageUnavailable,
            phase: ControllerCatalogInitializationPhase.awaitingUserStorage,
          ),
        ),
        AsyncData(
          ControllerCatalogInitializationFailed(
            code: ControllerCatalogInitializationFailureCode.unexpected,
            phase: ControllerCatalogInitializationPhase.repairingConfiguration,
          ),
        ),
        AsyncError(
          StateError('unclassified provider failure'),
          StackTrace.empty,
        ),
      ];
      for (final state in results) {
        final resources = TestResources();
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await resources.dispose();
        });
        final fixture = _createControllerProductPageFixture(
          resources,
          overrides: [
            controllerCatalogInitializationProvider.overrideWith((ref) async {
              return state.requireValue;
            }),
          ],
        );
        if (state is AsyncError<ControllerCatalogInitializationResult>) {
          // An async Provider error cannot be represented by its Future value.
          fixture.container.invalidate(controllerCatalogInitializationProvider);
        }
        await _pumpControllerProductPage(tester, fixture.container);
        expect(find.text('用户数据暂不可用，请重新登录或稍后重试'), findsOneWidget);
        expect(
          find.bySemanticsIdentifier('controller.waveform-load.retry'),
          findsNothing,
        );
        expect(
          find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
          findsNothing,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );

  testWidgets('controller.screen.stale-initialization-result.is-silent', (
    tester,
  ) async {
    final resources = TestResources();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await resources.dispose();
    });
    const staleWaveform = Waveform(
      id: 701,
      name: '不应展示的旧用户波形',
      channel: WaveformChannel.swing,
      isBuiltIn: false,
    );
    final fixture = _createControllerProductPageFixture(
      resources,
      overrides: [
        controllerCatalogInitializationProvider.overrideWith(
          (ref) async => const ControllerCatalogInitializationStale(),
        ),
        waveformsProvider.overrideWith((ref) async {
          return const [staleWaveform];
        }),
      ],
    );
    await _pumpControllerProductPage(tester, fixture.container);

    expect(
      find.bySemanticsIdentifier('controller.waveform-load.error'),
      findsNothing,
    );
    expect(
      find.bySemanticsIdentifier('controller.waveform-load.retry'),
      findsNothing,
    );
    expect(
      find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
      findsNothing,
    );
    expect(find.text(staleWaveform.name), findsNothing);
  });

  testWidgets(
    'controller.screen.committed-catalog-publication-failure.refreshes-readable-data',
    (tester) async {
      final resources = TestResources();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      var initializationAttempts = 0;
      var waveformReads = 0;
      const waveform = Waveform(
        id: 801,
        waveformKey: 'official:801',
        name: '已提交波形',
        channel: WaveformChannel.swing,
        officialKey: 'official:801',
        isBuiltIn: true,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      final fixture = _createControllerProductPageFixture(
        resources,
        apiClient: _NeverCompletingConfigApiClient(),
        overrides: [
          controllerCatalogInitializationProvider.overrideWith((ref) async {
            initializationAttempts++;
            return ControllerCatalogInitializationFailed(
              code:
                  ControllerCatalogInitializationFailureCode
                      .readRefreshPublicationFailed,
              phase: ControllerCatalogInitializationPhase.publishingReadRefresh,
            );
          }),
          waveformsProvider.overrideWith((ref) async {
            waveformReads++;
            return const [waveform];
          }),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const [
              FavoriteSlot(
                channel: WaveformChannel.swing,
                page: 0,
                index: 0,
                waveformId: 801,
              ),
            ],
          ),
        ],
      );
      await _pumpControllerProductPage(tester, fixture.container);
      await tester.pump();

      expect(find.text(waveform.name), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.waveform-load.error'),
        findsNothing,
      );
      expect(initializationAttempts, 1);
      expect(waveformReads, 2, reason: '提交后仅自动刷新一次下游读取');
    },
  );

  testWidgets(
    'controller.screen.read-retry.does-not-rerun-catalog-initialization',
    (tester) async {
      final resources = TestResources();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      var initializationAttempts = 0;
      var waveformReads = 0;
      final fixture = _createControllerProductPageFixture(
        resources,
        apiClient: _NeverCompletingConfigApiClient(),
        overrides: [
          controllerCatalogInitializationProvider.overrideWith((ref) async {
            initializationAttempts++;
            return const ControllerCatalogInitializationSucceeded(
              authoritySource: OfficialCatalogAuthoritySource.bundled,
              authorityRevision: 1,
              authorityHash: 'read-retry',
              readRefreshRevision: 1,
            );
          }),
          waveformsProvider.overrideWith((ref) async {
            waveformReads++;
            if (waveformReads == 1) throw StateError('first read fails');
            return const <Waveform>[];
          }),
        ],
      );
      await _pumpControllerProductPage(tester, fixture.container);
      final initializationBeforeRetry = initializationAttempts;
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pumpAndSettle();

      expect(waveformReads, 2);
      expect(initializationAttempts, initializationBeforeRetry);
    },
  );

  testWidgets(
    'controller.screen.configuration-reset.account-switch-during-confirmation.is-silent',
    (tester) async {
      final resources = TestResources();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      var initializationAttempts = 0;
      final fixture = _createControllerProductPageFixture(
        resources,
        overrides: [
          controllerCatalogInitializationProvider.overrideWith((ref) async {
            initializationAttempts++;
            return ControllerCatalogInitializationFailed(
              code:
                  ControllerCatalogInitializationFailureCode
                      .configurationRepairFailed,
              phase:
                  ControllerCatalogInitializationPhase.repairingConfiguration,
            );
          }),
        ],
      );
      final lifecycle = fixture.container.read(sessionLifecycleProvider);
      lifecycle.beginSession('first-user');
      await _pumpControllerProductPage(tester, fixture.container);
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
      );
      await tester.pumpAndSettle();

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('second-user');
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-reset.confirm'),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      // 账号切换会使确认前的旧会话操作失效；不应为旧会话补跑初始化。
      expect(initializationAttempts, 2);
      expect(find.text('已恢复官方默认预设'), findsNothing);
      expect(find.text('重置失败，请稍后重试'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'controller.screen.configuration-reset.rebuilds-through-reset-coordinator',
    (tester) async {
      final resources = TestResources();
      SharedPreferences.setMockInitialValues({});
      final storageFixture = (await tester.runAsync(FakeUserStorage.create))!;
      final storage =
          (await tester.runAsync(() => storageFixture.open('reset-user')))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      var initializationAttempts = 0;
      late _RecordingResetCoordinator resetCoordinator;
      final fixture = _createControllerProductPageFixture(
        resources,
        apiClient: _NeverCompletingConfigApiClient(),
        overrides: [
          userStorageNotifierProvider.overrideWith(
            () => _ReadyUserStorageNotifier(storage),
          ),
          controllerCatalogInitializationProvider.overrideWith((ref) async {
            initializationAttempts++;
            if (initializationAttempts <= 2) {
              return ControllerCatalogInitializationFailed(
                code:
                    ControllerCatalogInitializationFailureCode
                        .configurationRepairFailed,
                phase:
                    ControllerCatalogInitializationPhase.repairingConfiguration,
              );
            }
            return const ControllerCatalogInitializationSucceeded(
              authoritySource: OfficialCatalogAuthoritySource.bundled,
              authorityRevision: 2,
              authorityHash: 'reset-success',
              readRefreshRevision: 1,
            );
          }),
        ],
        databaseOverrides:
            (database) => [
              controllerConfigurationResetCoordinatorProvider.overrideWith((
                ref,
              ) {
                return resetCoordinator = _RecordingResetCoordinator(
                  repairCoordinator: ControllerConfigurationRepairCoordinator(
                    database.controllerDaoFor(),
                  ),
                  onReset:
                      (_) => ControllerConfigurationResetSuccess(
                        authoritySource: OfficialCatalogAuthoritySource.bundled,
                        authorityRevision: 2,
                        authorityHash: 'reset-success',
                        repairSummary: _emptyRepairSummary(),
                        readRefreshRevision: 1,
                      ),
                );
              }),
            ],
      );
      fixture.container
          .read(sessionLifecycleProvider)
          .beginSession('reset-user');
      await _pumpControllerProductPage(tester, fixture.container);
      expect(
        fixture.container.read(sessionLifecycleProvider).activeLease,
        isNotNull,
      );
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-reset.confirm'),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(initializationAttempts, 3);
      expect(resetCoordinator.calls, 1);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(storageFixture.dispose);
    },
  );

  testWidgets(
    'controller.screen.configuration-reset.committed-but-unpublished.refreshes-without-second-reset',
    (tester) async {
      final resources = TestResources();
      SharedPreferences.setMockInitialValues({});
      final storageFixture = (await tester.runAsync(FakeUserStorage.create))!;
      final storage =
          (await tester.runAsync(() => storageFixture.open('reset-user')))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      var initializationAttempts = 0;
      late _RecordingResetCoordinator resetCoordinator;
      final fixture = _createControllerProductPageFixture(
        resources,
        apiClient: _NeverCompletingConfigApiClient(),
        overrides: [
          userStorageNotifierProvider.overrideWith(
            () => _ReadyUserStorageNotifier(storage),
          ),
          controllerCatalogInitializationProvider.overrideWith((ref) async {
            initializationAttempts++;
            if (initializationAttempts <= 2) {
              return ControllerCatalogInitializationFailed(
                code:
                    ControllerCatalogInitializationFailureCode
                        .configurationRepairFailed,
                phase:
                    ControllerCatalogInitializationPhase.repairingConfiguration,
              );
            }
            return const ControllerCatalogInitializationSucceeded(
              authoritySource: OfficialCatalogAuthoritySource.bundled,
              authorityRevision: 2,
              authorityHash: 'reset-committed',
              readRefreshRevision: 0,
            );
          }),
        ],
        databaseOverrides:
            (database) => [
              controllerConfigurationResetCoordinatorProvider.overrideWith((
                ref,
              ) {
                return resetCoordinator = _RecordingResetCoordinator(
                  repairCoordinator: ControllerConfigurationRepairCoordinator(
                    database.controllerDaoFor(),
                  ),
                  onReset:
                      (_) =>
                          ControllerConfigurationResetCommittedButUnpublished(
                            repairSummary: _emptyRepairSummary(),
                            diagnostics: [StateError('publication failed')],
                          ),
                );
              }),
            ],
      );
      fixture.container
          .read(sessionLifecycleProvider)
          .beginSession('reset-user');
      await _pumpControllerProductPage(tester, fixture.container);
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.retry'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform-reset.confirm'),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(initializationAttempts, greaterThanOrEqualTo(3));
      expect(resetCoordinator.calls, 1);
      expect(find.text('已恢复官方默认预设，正在刷新页面'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(storageFixture.dispose);
    },
  );

  testWidgets(
    'controller.screen.configuration-reset.failure-keeps-recoverable-state',
    (tester) async {
      for (final failure in [
        ControllerConfigurationResetFailureKind.authorityUnavailable,
        ControllerConfigurationResetFailureKind.invalidAuthority,
        ControllerConfigurationResetFailureKind.storageFailure,
      ]) {
        final resources = TestResources();
        SharedPreferences.setMockInitialValues({});
        final storageFixture = (await tester.runAsync(FakeUserStorage.create))!;
        final storage =
            (await tester.runAsync(() => storageFixture.open('reset-user')))!;
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await resources.dispose();
        });
        var initializationAttempts = 0;
        late _RecordingResetCoordinator resetCoordinator;
        final fixture = _createControllerProductPageFixture(
          resources,
          apiClient: _NeverCompletingConfigApiClient(),
          overrides: [
            userStorageNotifierProvider.overrideWith(
              () => _ReadyUserStorageNotifier(storage),
            ),
            controllerCatalogInitializationProvider.overrideWith((ref) async {
              initializationAttempts++;
              return ControllerCatalogInitializationFailed(
                code:
                    ControllerCatalogInitializationFailureCode
                        .configurationRepairFailed,
                phase:
                    ControllerCatalogInitializationPhase.repairingConfiguration,
              );
            }),
          ],
          databaseOverrides:
              (database) => [
                controllerConfigurationResetCoordinatorProvider.overrideWith((
                  ref,
                ) {
                  return resetCoordinator = _RecordingResetCoordinator(
                    repairCoordinator: ControllerConfigurationRepairCoordinator(
                      database.controllerDaoFor(),
                    ),
                    onReset:
                        (_) =>
                            ControllerConfigurationResetFailure(kind: failure),
                  );
                }),
              ],
        );
        fixture.container
            .read(sessionLifecycleProvider)
            .beginSession('reset-user');
        await _pumpControllerProductPage(tester, fixture.container);
        await tester.tap(
          find.bySemanticsIdentifier('controller.waveform-load.retry'),
        );
        await tester.pump();
        await tester.pump();
        await tester.tap(
          find.bySemanticsIdentifier('controller.waveform-load.reinitialize'),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.bySemanticsIdentifier('controller.waveform-reset.confirm'),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        expect(resetCoordinator.calls, 1);
        expect(initializationAttempts, 2);
        expect(find.text('控制器配置修复失败'), findsOneWidget);
        expect(find.text('已恢复官方默认预设'), findsNothing);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(storageFixture.dispose);
      }
    },
  );

  testWidgets(
    'controller.screen.selected-waveforms-resolve-to-their-slot-pages',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(_TestBleConnectionManager(), (manager) {
        manager.dispose();
      });
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (arbitrator) => arbitrator.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (player) => player.dispose(),
      );
      final apiClient = _NoRemoteConfigApiClient();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });

      const swing = Waveform(
        id: 101,
        waveformKey: 'custom:101',
        name: '第3页摇摆已选波形',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      const vibration = Waveform(
        id: 202,
        waveformKey: 'custom:202',
        name: '第3页震动已选波形',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      const slots = [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 2,
          index: 1,
          waveformId: 101,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 2,
          index: 2,
          waveformId: 202,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerRepositoryProvider.overrideWithValue(repository),
            _catalogAlreadyInitializedOverride(),
            waveformsProvider.overrideWith((ref) async => [swing, vibration]),
            favoriteSlotsProvider.overrideWith((ref) async => slots),
            apiClientProvider.overrideWithValue(apiClient),
            waveformPlayerServiceProvider.overrideWithValue(player),
            waveformUsageLogServiceProvider.overrideWithValue(
              WaveformUsageLogService(
                repository: repository,
                apiClient: apiClient,
                bleConnectionManager: manager,
              ),
            ),
          ],
          child: const MaterialApp(home: _ControllerProductPageHost()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(swing.name), findsOneWidget);
      expect(find.text(vibration.name), findsOneWidget);
    },
  );

  testWidgets('controller.screen.settings-entry-opens-matching-channel', (
    tester,
  ) async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final manager = resources.own(_TestBleConnectionManager(), (manager) {
      manager.dispose();
    });
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    final arbitrator = resources.own(
      BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      ),
      (arbitrator) => arbitrator.dispose(),
    );
    final player = resources.own(
      WaveformPlayerService(arbitrator),
      (player) => player.dispose(),
    );
    final apiClient = _NoRemoteConfigApiClient();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await resources.dispose();
    });

    const swing = Waveform(
      id: 301,
      name: '摇摆入口波形',
      channel: WaveformChannel.swing,
      isBuiltIn: false,
    );
    const vibration = Waveform(
      id: 302,
      name: '震动入口波形',
      channel: WaveformChannel.vibration,
      isBuiltIn: false,
    );
    const slots = [
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: 301,
      ),
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: 302,
      ),
    ];
    final router = resources.own(
      GoRouter(
        initialLocation: '/controller',
        routes: [
          GoRoute(
            path: '/controller',
            builder: (_, _) => const _ControllerProductPageHost(),
          ),
          GoRoute(
            path: '/edit-waveforms',
            name: RouteNames.editWaveformsMain,
            builder:
                (_, state) => EditWaveformsMainScreen(
                  initialChannel: state.extra! as WaveformChannel,
                ),
          ),
        ],
      ),
      (router) => router.dispose(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => [swing, vibration]),
          favoriteSlotsProvider.overrideWith((ref) async => slots),
          apiClientProvider.overrideWithValue(apiClient),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: apiClient,
              bleConnectionManager: manager,
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(_settingsButton(tester, 'one-swing'));
    await tester.pumpAndSettle();
    expect(find.byType(EditWaveformsMainScreen), findsOneWidget);
    expect(_isSelected(tester, 'controller.waveform.channel.swing'), isTrue);
    expect(
      _isSelected(tester, 'controller.waveform.channel.vibration'),
      isFalse,
    );

    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(_settingsButton(tester, 'one-vibration'));
    await tester.pumpAndSettle();
    expect(find.byType(EditWaveformsMainScreen), findsOneWidget);
    expect(
      _isSelected(tester, 'controller.waveform.channel.vibration'),
      isTrue,
    );
    expect(_isSelected(tester, 'controller.waveform.channel.swing'), isFalse);
  });

  testWidgets(
    'signal.mode.non-story-navigation-keeps-selected-mode-and-intensity-without-ready-target',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(_TestBleConnectionManager(), (manager) {
        manager.dispose();
      });
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (arbitrator) => arbitrator.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (player) => player.dispose(),
      );
      final apiClient = _NoRemoteConfigApiClient();
      final container = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const <FavoriteSlot>[],
          ),
          apiClientProvider.overrideWithValue(apiClient),
          bleSignalArbitratorProvider.overrideWithValue(arbitrator),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: apiClient,
              bleConnectionManager: manager,
            ),
          ),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      final router = resources.own(
        GoRouter(
          initialLocation: '/controller',
          routes: [
            GoRoute(
              path: '/controller',
              builder: (_, _) => const ControllerProductPage(),
            ),
            GoRoute(
              path: '/other',
              builder: (_, _) => const Scaffold(body: Text('其他页面')),
            ),
          ],
        ),
        (router) => router.dispose(),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final mode = container.read(signalModeNotifierProvider.notifier);
      // This navigation test models an already authenticated user. The session
      // gate is deliberately closed by default in anonymous test containers.
      container.read(sessionLifecycleProvider).beginSession('controller-user');
      mode.activateSessionOutput();
      expect(mode.setPresetSwingIntensity(66), isTrue);
      expect(container.read(signalModeNotifierProvider), SignalMode.preset);

      router.go('/other');
      await tester.pumpAndSettle();

      expect(find.text('其他页面'), findsOneWidget);
      expect(container.read(signalModeNotifierProvider), SignalMode.preset);
      expect(
        container.read(oneControllerStateNotifierProvider).swingIntensity,
        66,
      );
      // This fixture deliberately has no Registry ready Entry. Navigation must
      // preserve the UI intent, but must not authorize a fallback singleton
      // output path when there is no exact logical-device target.
      expect(arbitrator.authorizedSource, isNull);

      // Stop the periodic fixture before WidgetTester verifies pending timers.
      player.stop();
      await arbitrator.stopAllOutput();
      await tester.pump();
    },
  );

  testWidgets(
    'controller.config.screen.renders-local-cards-during-remote-check',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final manager = resources.own(_TestBleConnectionManager(), (value) {
        value.dispose();
      });
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (value) => value.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (value) => value.dispose(),
      );
      final api = resources.own(
        _DeferredConfigApiClient(postResults: const {}),
        (value) => value.completeOutstanding(),
      );
      final container = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const <FavoriteSlot>[],
          ),
          apiClientProvider.overrideWithValue(api),
          bleSignalArbitratorProvider.overrideWithValue(arbitrator),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: api,
              bleConnectionManager: manager,
            ),
          ),
          backgroundDeviceControlBridgeProvider.overrideWithValue(
            _RecordingBackgroundDeviceControlBridge(),
          ),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      final dataVersions = <int>[];
      container.listen<int>(
        controllerConfigurationReadRefreshProvider,
        (_, next) => dataVersions.add(next),
        fireImmediately: true,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _ControllerProductPageHost()),
        ),
      );
      await tester.pumpAndSettle();
      container.read(sessionLifecycleProvider).beginSession('screen-user');
      final sync = container.read(waveformConfigSyncCoordinatorProvider);
      final running = sync.startForActiveSession();
      await tester.pump();

      expect(find.text('摇摆设置'), findsOneWidget);
      expect(find.text('震动设置'), findsOneWidget);
      expect(find.text('常用配置更新'), findsNothing);

      final editing = container.read(waveformConfigEditingSessionProvider);
      final editingToken = editing.begin();

      api.complete(
        ApiEndpoints.querySwing,
        _remoteConfigResponse('cloud swing'),
      );
      api.complete(
        ApiEndpoints.queryVibration,
        _remoteConfigResponse('cloud vibration'),
      );
      await running;
      await tester.pumpAndSettle();

      expect(find.text('常用配置更新'), findsNothing);
      editing.end(editingToken);
      await tester.pumpAndSettle();

      expect(find.text('常用配置更新'), findsOneWidget);
      expect(find.textContaining('摇摆 / 震动'), findsOneWidget);
      await tester.tap(
        find.bySemanticsIdentifier('controller.remote-config.keep-local'),
      );
      await tester.pump();
      expect(find.text('正在保存本地配置'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('正在保存本地配置'), findsOneWidget);
      await tester.pump();
      expect(api.postCount, 1);
      api.completeNextPost();
      await tester.pump();
      expect(api.postCount, 2);
      // 摇摆已经成功，但震动仍在处理：不可提前关闭统一处理弹窗，
      // 也不得因摇摆已提交而提前刷新底层卡片。
      expect(find.text('正在保存本地配置'), findsOneWidget);
      expect(dataVersions, [0]);
      api.completeNextPost(response: const {'code': 500});
      await tester.pump();
      expect(find.text('正在保存本地配置'), findsNothing);
      // Closing the route and inserting the overlay are consecutive async UI
      // turns; advance both without reaching the 1.6s toast timeout.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('震动 配置同步失败，其余配置已完成'), findsOneWidget);
      // `_TopBanner` 的延迟计时器在上一帧插入 Overlay 时才创建；先
      // 推进展示期，再单独推进退场动画和其完成回调。
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(api.hasPendingRequests, isFalse);
      expect(dataVersions, [0], reason: '保留本地只变更出站队列，处理期间及结束后都不应重载卡片');
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.vibration),
        isNotNull,
        reason: '失败频道必须保留出站队列，供下次会话重试',
      );
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.swing),
        isNull,
        reason: '成功频道的出站队列必须完成并清除',
      );
    },
  );

  testWidgets(
    'controller.config.screen.account-switch-dismisses-stale-confirmation',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final manager = resources.own(_TestBleConnectionManager(), (value) {
        value.dispose();
      });
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (value) => value.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (value) => value.dispose(),
      );
      final api = resources.own(
        _DeferredConfigApiClient(),
        (value) => value.completeOutstanding(),
      );
      final container = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const <FavoriteSlot>[],
          ),
          apiClientProvider.overrideWithValue(api),
          bleSignalArbitratorProvider.overrideWithValue(arbitrator),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: api,
              bleConnectionManager: manager,
            ),
          ),
          backgroundDeviceControlBridgeProvider.overrideWithValue(
            _RecordingBackgroundDeviceControlBridge(),
          ),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      final dataVersions = <int>[];
      container.listen<int>(
        controllerConfigurationReadRefreshProvider,
        (_, next) => dataVersions.add(next),
        fireImmediately: true,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _ControllerProductPageRouteHost()),
        ),
      );
      await tester.pumpAndSettle();
      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('screen-user');
      final sync = container.read(waveformConfigSyncCoordinatorProvider);
      final started = sync.startForActiveSession();
      await tester.pump();
      final editing = container.read(waveformConfigEditingSessionProvider);
      final editingToken = editing.begin();
      api.complete(
        ApiEndpoints.querySwing,
        _remoteConfigResponse('cloud swing'),
      );
      api.complete(
        ApiEndpoints.queryVibration,
        _remoteConfigResponse('cloud vibration'),
      );
      await started;
      editing.end(editingToken);
      expect(await sync.pendingForController(), isNotEmpty);
      container.read(waveformConfigSyncVersionProvider.notifier).state++;
      await tester.pumpAndSettle();

      expect(find.text('常用配置更新'), findsOneWidget);

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('other-user');
      await tester.pumpAndSettle();

      expect(find.text('常用配置更新'), findsNothing);
      expect(find.byType(ControllerProductPage), findsOneWidget);
      expect(find.text('配置同步完成'), findsNothing);
      expect(find.textContaining('配置同步失败'), findsNothing);
      expect(dataVersions, [0]);
    },
  );

  testWidgets(
    'controller.config.screen.account-switch-during-confirmation-preparation-is-silent',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final repository = _DeferredPendingControllerRepository(
        database.controllerDaoFor(),
        database.db.userDao,
      )..blockPendingReads = true;
      final manager = resources.own(_TestBleConnectionManager(), (value) {
        value.dispose();
      });
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (value) => value.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (value) => value.dispose(),
      );
      final api = resources.own(
        _DeferredConfigApiClient(),
        (value) => value.completeOutstanding(),
      );
      final container = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const <FavoriteSlot>[],
          ),
          apiClientProvider.overrideWithValue(api),
          bleSignalArbitratorProvider.overrideWithValue(arbitrator),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: api,
              bleConnectionManager: manager,
            ),
          ),
          backgroundDeviceControlBridgeProvider.overrideWithValue(
            _RecordingBackgroundDeviceControlBridge(),
          ),
        ],
      );
      addTearDown(() async {
        repository.releasePendingReads();
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      final dataVersions = <int>[];
      container.listen<int>(
        controllerConfigurationReadRefreshProvider,
        (_, next) => dataVersions.add(next),
        fireImmediately: true,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _ControllerProductPageHost()),
        ),
      );
      await tester.pumpAndSettle();
      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('screen-user');
      final coordinator = container.read(waveformConfigSyncCoordinatorProvider);
      final started = coordinator.startForActiveSession();
      await tester.pump();
      api.complete(
        ApiEndpoints.querySwing,
        _remoteConfigResponse('cloud swing'),
      );
      api.complete(
        ApiEndpoints.queryVibration,
        _remoteConfigResponse('cloud vibration'),
      );
      // Start the same pending-state preparation used by the page explicitly.
      // Relying on a post-frame callback here races with session establishment
      // and can leave waitForPendingRead() blocked forever.
      final preparing = coordinator.pendingForController();
      await repository.waitForPendingRead();

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('other-user');
      repository.releasePendingReads();
      await preparing;
      await started;
      await tester.pumpAndSettle();

      expect(find.text('常用配置更新'), findsNothing);
      expect(find.text('配置同步完成'), findsNothing);
      expect(find.textContaining('配置同步失败'), findsNothing);
      expect(dataVersions, [0]);
    },
  );

  testWidgets(
    'controller.config.screen.keep-local-cancelled-by-account-switch-is-silent',
    (tester) async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final manager = resources.own(_TestBleConnectionManager(), (value) {
        value.dispose();
      });
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (value) => value.dispose(),
      );
      final player = resources.own(
        WaveformPlayerService(arbitrator),
        (value) => value.dispose(),
      );
      final api = resources.own(
        _DeferredConfigApiClient(),
        (value) => value.completeOutstanding(),
      );
      final container = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          _catalogAlreadyInitializedOverride(),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const <FavoriteSlot>[],
          ),
          apiClientProvider.overrideWithValue(api),
          bleSignalArbitratorProvider.overrideWithValue(arbitrator),
          waveformPlayerServiceProvider.overrideWithValue(player),
          waveformUsageLogServiceProvider.overrideWithValue(
            WaveformUsageLogService(
              repository: repository,
              apiClient: api,
              bleConnectionManager: manager,
            ),
          ),
          backgroundDeviceControlBridgeProvider.overrideWithValue(
            _RecordingBackgroundDeviceControlBridge(),
          ),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await resources.dispose();
      });
      final dataVersions = <int>[];
      container.listen<int>(
        controllerConfigurationReadRefreshProvider,
        (_, next) => dataVersions.add(next),
        fireImmediately: true,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _ControllerProductPageRouteHost()),
        ),
      );
      await tester.pumpAndSettle();
      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('screen-user');
      final sync = container.read(waveformConfigSyncCoordinatorProvider);
      final started = sync.startForActiveSession();
      await tester.pump();
      final editing = container.read(waveformConfigEditingSessionProvider);
      final editingToken = editing.begin();
      api.complete(
        ApiEndpoints.querySwing,
        _remoteConfigResponse('cloud swing'),
      );
      api.complete(
        ApiEndpoints.queryVibration,
        _remoteConfigResponse('cloud vibration'),
      );
      await started;
      editing.end(editingToken);
      expect(await sync.pendingForController(), isNotEmpty);
      container.read(waveformConfigSyncVersionProvider.notifier).state++;
      await tester.pumpAndSettle();

      await tester.tap(
        find.bySemanticsIdentifier('controller.remote-config.keep-local'),
      );
      await tester.pump();
      expect(find.text('正在保存本地配置'), findsOneWidget);
      expect(api.postCount, 1);

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('other-user');
      api.completeNextPost();
      await tester.pumpAndSettle();

      expect(find.text('正在保存本地配置'), findsNothing);
      expect(find.byType(ControllerProductPage), findsOneWidget);
      expect(find.text('配置同步完成'), findsNothing);
      expect(find.textContaining('配置同步失败'), findsNothing);
      expect(dataVersions, [0]);
      expect(api.postCount, 1, reason: '取消后不得继续上传另一频道');
    },
  );

  testWidgets('controller.config.use-cloud.empty-channel-shows-sync-failure', (
    tester,
  ) async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    final manager = resources.own(_TestBleConnectionManager(), (value) {
      value.dispose();
    });
    final arbitrator = resources.own(
      BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      ),
      (value) => value.dispose(),
    );
    final player = resources.own(
      WaveformPlayerService(arbitrator),
      (value) => value.dispose(),
    );
    final api = _SequencedConfigApiClient({
      ApiEndpoints.querySwing: [
        _remoteConfigResponse('cloud swing'),
        const {
          'code': 200,
          'data': {'optionalWaveformsData': []},
        },
      ],
      ApiEndpoints.queryVibration: [
        _remoteConfigResponse('cloud vibration'),
        const {
          'code': 200,
          'data': {'optionalWaveformsData': []},
        },
      ],
    });
    final container = resources.providerContainer(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        _catalogAlreadyInitializedOverride(),
        waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
        favoriteSlotsProvider.overrideWith(
          (ref) async => const <FavoriteSlot>[],
        ),
        apiClientProvider.overrideWithValue(api),
        bleSignalArbitratorProvider.overrideWithValue(arbitrator),
        waveformPlayerServiceProvider.overrideWithValue(player),
        waveformUsageLogServiceProvider.overrideWithValue(
          WaveformUsageLogService(
            repository: repository,
            apiClient: api,
            bleConnectionManager: manager,
          ),
        ),
        backgroundDeviceControlBridgeProvider.overrideWithValue(
          _RecordingBackgroundDeviceControlBridge(),
        ),
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await resources.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: _ControllerProductPageHost()),
      ),
    );
    await tester.pumpAndSettle();
    container.read(sessionLifecycleProvider).beginSession('screen-user');
    await container
        .read(waveformConfigSyncCoordinatorProvider)
        .startForActiveSession();
    final originalSwingSlots = await repository.getFavoriteSlotsByChannel(
      WaveformChannel.swing,
    );
    final originalVibrationSlots = await repository.getFavoriteSlotsByChannel(
      WaveformChannel.vibration,
    );
    await tester.pumpAndSettle();

    expect(find.text('常用配置更新'), findsOneWidget);
    await tester.tap(
      find.bySemanticsIdentifier('controller.remote-config.use-cloud'),
    );
    await tester.pumpAndSettle();

    expect(find.text('正在同步自定义配置'), findsNothing);
    expect(find.text('摇摆、震动 配置同步失败，已保留待重试'), findsOneWidget);
    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
      originalSwingSlots,
    );
    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
      originalVibrationSlots,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  });
}

Override _catalogAlreadyInitializedOverride() =>
    controllerCatalogInitializationProvider.overrideWith(
      (ref) async => const ControllerCatalogInitializationSucceeded(
        authoritySource: OfficialCatalogAuthoritySource.bundled,
        authorityRevision: 1,
        authorityHash: 'test-authority',
        readRefreshRevision: 0,
      ),
    );

_ControllerProductPageFixture _createControllerProductPageFixture(
  TestResources resources, {
  required List<Override> overrides,
  List<Override> Function(TestDatabase database)? databaseOverrides,
  ApiClient? apiClient,
  OmaoProductId connectedProduct = OmaoProductId.omaoOne,
  ControllerConnectionFlowState? connectionFlowState,
  DeviceConnectionStoreState? deviceStoreState,
}) {
  final database = resources.own(
    TestDatabase(),
    (database) => database.close(),
  );
  final manager = resources.own(_TestBleConnectionManager(), (manager) {
    manager.dispose();
  });
  final repository = ControllerRepositoryImpl(
    database.controllerDaoFor(),
    database.db.userDao,
  );
  final arbitrator = resources.own(
    BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    ),
    (arbitrator) => arbitrator.dispose(),
  );
  final player = resources.own(
    WaveformPlayerService(arbitrator),
    (player) => player.dispose(),
  );
  final configuredApiClient = apiClient ?? _NoRemoteConfigApiClient();
  final container = resources.providerContainer(
    overrides: [
      controllerConnectionFlowProvider.overrideWith(
        () => _MutableControllerConnectionFlow(
          connectionFlowState ??
              ControllerConnectionFlowState(
                deviceName: '初始化测试设备',
                batteryLevel: 72,
                connectionStatus: DeviceConnectionStatus.connected,
                connectedProduct: connectedProduct,
              ),
        ),
      ),
      controllerRepositoryProvider.overrideWithValue(repository),
      if (deviceStoreState != null)
        deviceConnectionStoreProvider.overrideWith(
          () => _MutableDeviceConnectionStore(deviceStoreState),
        ),
      waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
      favoriteSlotsProvider.overrideWith((ref) async => const <FavoriteSlot>[]),
      bleSignalArbitratorProvider.overrideWithValue(arbitrator),
      apiClientProvider.overrideWithValue(configuredApiClient),
      waveformPlayerServiceProvider.overrideWithValue(player),
      waveformUsageLogServiceProvider.overrideWithValue(
        WaveformUsageLogService(
          repository: repository,
          apiClient: configuredApiClient,
          bleConnectionManager: manager,
        ),
      ),
      backgroundDeviceControlBridgeProvider.overrideWithValue(
        _RecordingBackgroundDeviceControlBridge(),
      ),
      ...overrides,
      ...?databaseOverrides?.call(database),
    ],
  );
  return _ControllerProductPageFixture(
    container: container,
    repository: repository,
    database: database,
  );
}

Future<void> _pumpControllerProductPage(
  WidgetTester tester,
  ProviderContainer container, {
  ControllerProduct product = ControllerProduct.omaoOne,
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: _ControllerProductPageHost(product: product)),
    ),
  );
  await tester.pump();
  await tester.pump();
}

class _ControllerProductPageHost extends StatelessWidget {
  const _ControllerProductPageHost({this.product = ControllerProduct.omaoOne});

  final ControllerProduct product;

  @override
  Widget build(BuildContext context) => ControllerScreen(
    products: [product],
    productPageBuilder:
        (context, product) => ControllerProductPage(product: product),
    connectDevicePageBuilder: (_) => const SizedBox(),
  );
}

class _ControllerProductPageFixture {
  const _ControllerProductPageFixture({
    required this.container,
    required this.repository,
    required this.database,
  });

  final ProviderContainer container;
  final ControllerRepositoryImpl repository;
  final TestDatabase database;
}

class _ReadyUserStorageNotifier extends UserStorageNotifier {
  _ReadyUserStorageNotifier(this.storage);

  final UserStorageService storage;

  @override
  AsyncValue<UserStorageService> build() => AsyncData(storage);
}

ControllerConfigurationRepairSummary _emptyRepairSummary() =>
    ControllerConfigurationRepairSummary(
      catalogPlan: null,
      customIntegrityPlan: null,
      waveformIdsByKey: const {},
      slotPlansByChannel: const {},
      repairedChannels: const {},
      usedAuthorityDefaultChannels: const {},
      catalogStateWritten: false,
    );

class _RecordingResetCoordinator
    extends ControllerConfigurationResetCoordinator {
  _RecordingResetCoordinator({
    required super.repairCoordinator,
    required this.onReset,
  }) : super(
         authorityResolver: const OfficialCatalogAuthorityResolver(
           cacheStore: _EmptyOfficialCatalogCacheStore(),
           bundledSource: DefaultBundledOfficialCatalogSource(),
           supportedCacheSchemaVersion: 1,
         ),
         snapshotValidator: const OfficialCatalogSnapshotValidator(),
         publishReadRefresh: () => 1,
       );

  final FutureOr<ControllerConfigurationResetOutcome> Function(
    ControllerConfigurationResetRequest request,
  )
  onReset;
  var calls = 0;

  @override
  Future<ControllerConfigurationResetOutcome> reset(
    ControllerConfigurationResetRequest request,
  ) async {
    calls++;
    return onReset(request);
  }
}

class _EmptyOfficialCatalogCacheStore implements OfficialCatalogCacheStore {
  const _EmptyOfficialCatalogCacheStore();

  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() async => null;
}

Map<String, dynamic> _remoteConfigResponse(String name) => {
  'code': 200,
  'data': {
    'optionalWaveformsData': [
      {
        'waveformName': name,
        'sliderValue': [
          {'value1': 50},
        ],
      },
    ],
  },
};

Finder _settingsButton(WidgetTester tester, String cardId) {
  final card = find.bySemanticsIdentifier('controller.motor-card.$cardId');
  expect(card, findsOneWidget);
  final icon = find.descendant(
    of: card,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName ==
              ControllerAssets.cardSetting,
    ),
  );
  return find.ancestor(of: icon, matching: find.byType(GestureDetector)).first;
}

bool _isSelected(WidgetTester tester, String identifier) {
  final finder = find.byWidgetPredicate(
    (widget) =>
        widget is Semantics && widget.properties.identifier == identifier,
  );
  expect(finder, findsOneWidget);
  // ignore: deprecated_member_use
  return tester.getSemantics(finder).hasFlag(SemanticsFlag.isSelected);
}

class _NoRemoteConfigApiClient extends ApiClient {
  _NoRemoteConfigApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async => const {};
}

class _NeverCompletingConfigApiClient extends ApiClient {
  _NeverCompletingConfigApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) => Completer<Map<String, dynamic>>().future;
}

class _DeferredConfigApiClient extends ApiClient {
  _DeferredConfigApiClient({this.postResults = const {}}) : super(Dio());

  final _responses = <String, Completer<Map<String, dynamic>>>{};
  final _posts = <Completer<Map<String, dynamic>>>[];
  final Map<String, Object> postResults;
  final postPaths = <String>[];
  final postBodies = <Object?>[];
  final postCompletionOrder = <String>[];

  int get postCount => _posts.length;

  bool get hasPendingRequests =>
      _responses.values.any((item) => !item.isCompleted) ||
      _posts.any((item) => !item.isCompleted);

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) => (_responses[path] ??= Completer<Map<String, dynamic>>()).future;

  void complete(String path, Map<String, dynamic> response) {
    _responses[path]!.complete(response);
  }

  Future<void> waitForGet(String path) async {
    while (!_responses.containsKey(path)) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    postPaths.add(path);
    postBodies.add(data);
    final completer = Completer<Map<String, dynamic>>();
    _posts.add(completer);
    final result = postResults[path];
    if (result != null) {
      Future<void>.microtask(() {
        postCompletionOrder.add(path);
        if (result is Map<String, dynamic>) {
          completer.complete(result);
        } else {
          completer.completeError(result);
        }
      });
    }
    return completer.future;
  }

  void completeNextPost({Map<String, dynamic> response = const {'code': 200}}) {
    final index = _posts.indexWhere((item) => !item.isCompleted);
    _posts[index].complete(response);
    postCompletionOrder.add(postPaths[index]);
  }

  /// Teardown fallback for a test that exits before advancing every controlled
  /// request. It completes, rather than errors, so disposal cannot create an
  /// unhandled asynchronous exception that hides the original assertion.
  void completeOutstanding() {
    for (final completer in _responses.values) {
      if (!completer.isCompleted) {
        completer.complete(const {
          'code': 200,
          'data': {'optionalWaveformsData': []},
        });
      }
    }
    for (final completer in _posts) {
      if (!completer.isCompleted) completer.complete(const {'code': 200});
    }
  }
}

class _DeferredPendingControllerRepository extends ControllerRepositoryImpl {
  _DeferredPendingControllerRepository(super.dao, super.userDao);

  var blockPendingReads = false;
  final _pendingReadStarted = Completer<void>();
  final _releasePendingReads = Completer<void>();

  Future<void> waitForPendingRead() => _pendingReadStarted.future;

  void releasePendingReads() {
    if (!_releasePendingReads.isCompleted) _releasePendingReads.complete();
  }

  @override
  Future<WaveformConfigSnapshot?> getPendingRemoteChannelConfig(
    WaveformChannel channel,
  ) async {
    if (blockPendingReads) {
      if (!_pendingReadStarted.isCompleted) _pendingReadStarted.complete();
      await _releasePendingReads.future;
    }
    return super.getPendingRemoteChannelConfig(channel);
  }
}

class _ControllerProductPageRouteHost extends StatefulWidget {
  const _ControllerProductPageRouteHost();

  @override
  State<_ControllerProductPageRouteHost> createState() =>
      _ControllerProductPageRouteHostState();
}

class _ControllerProductPageRouteHostState
    extends State<_ControllerProductPageRouteHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const _ControllerProductPageHost(),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.expand());
}

class _SequencedConfigApiClient extends ApiClient {
  _SequencedConfigApiClient(Map<String, List<Map<String, dynamic>>> responses)
    : _responses = {
        for (final entry in responses.entries) entry.key: [...entry.value],
      },
      super(Dio());

  final Map<String, List<Map<String, dynamic>>> _responses;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    final responses = _responses[path];
    if (responses == null || responses.isEmpty) {
      throw StateError('No fake response left for $path');
    }
    return responses.removeAt(0);
  }
}

class _TestBleConnectionManager extends BleConnectionManager {
  final _states = StreamController<BleConnectionState>.broadcast();

  @override
  bool get isConnected => true;

  @override
  bool get hasActiveLink => true;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async => true;

  @override
  Future<void> dispose() => _states.close();
}

BleManagedConnection _pickerConnection({
  required String logicalDeviceId,
  required String displayName,
  required int batteryLevel,
  String profileId = 'test.profile',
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

class _MutableControllerConnectionFlow
    extends ControllerConnectionFlowController {
  _MutableControllerConnectionFlow(this._initialState);

  final ControllerConnectionFlowState _initialState;

  @override
  ControllerConnectionFlowState build() => _initialState;

  void update(ControllerConnectionFlowState next) {
    state = next;
  }

  @override
  void selectCurrentDevice(String logicalDeviceId) {
    BleManagedConnection? selected;
    for (final connection in state.managedConnections) {
      if (connection.logicalDeviceId == logicalDeviceId) {
        selected = connection;
        break;
      }
    }
    if (selected == null) return;
    final batteryValue = selected.deviceInfo['batteryLevel'];
    state = state.copyWith(
      selectedLogicalDeviceId: logicalDeviceId,
      deviceName: selected.displayName,
      batteryLevel: batteryValue is num ? batteryValue.toInt() : 0,
      connectionStatus: DeviceConnectionStatus.connected,
    );
  }
}

class _MutableDeviceConnectionStore extends DeviceConnectionStore {
  _MutableDeviceConnectionStore(this._initialState);

  final DeviceConnectionStoreState _initialState;

  @override
  DeviceConnectionStoreState build() => _initialState;

  void update(DeviceConnectionStoreState next) => state = next;
}

class _IdleControllerStateNotifier extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() => const OneControllerUiState();
}

DeviceConnectionStoreState _readyDeviceConnectionStoreState() {
  final connection = _pickerConnection(
    logicalDeviceId: 'logical-one',
    displayName: 'Flow device',
    batteryLevel: 88,
    profileId: OmaoOneBleProfileConfiguration.profileId,
  );
  return DeviceConnectionStoreState(
    devicesByLogicalDeviceId: <String, DeviceConnectionViewState>{
      connection.logicalDeviceId: DeviceConnectionViewState(
        logicalDeviceId: connection.logicalDeviceId,
        platformDeviceId: connection.platformDeviceId,
        connectionSessionId: connection.connectionSessionId,
        connectionState: connection.state,
        displayName: 'Flow device',
        batteryLevel: 88,
        isOutputAvailable: true,
        profileId: OmaoOneBleProfileConfiguration.profileId,
        product: OmaoProductId.omaoOne,
        managedConnection: connection,
      ),
    },
    selectedLogicalDeviceId: connection.logicalDeviceId,
  );
}

class _RecordingBackgroundDeviceControlBridge
    extends BackgroundDeviceControlBridge {
  int hideCalls = 0;
  bool? lastIsConnected;

  @override
  Stream<BackgroundControlNativeAction> get actionStream =>
      const Stream.empty();

  @override
  Future<bool> isOverlayPermissionGranted() async => true;

  @override
  Future<bool> showFloatingWindow({required int sessionGeneration}) async =>
      true;

  @override
  Future<void> hideFloatingWindow() async {
    hideCalls += 1;
  }

  @override
  Future<void> moveAppToBackground({required int sessionGeneration}) async {}

  @override
  Future<void> syncFloatingUi({
    required int sessionGeneration,
    required String swingStatus,
    required String vibrationStatus,
    required bool isConnected,
  }) async {
    lastIsConnected = isConnected;
  }

  @override
  void dispose() {}
}
