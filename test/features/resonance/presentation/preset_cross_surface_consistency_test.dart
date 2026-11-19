import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/platform/background_device_control_bridge.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_mode.dart';
import 'package:omao_app/core/theme/appearance/appearance_tokens.dart';
import 'package:omao_app/features/controller/application/models/controller_catalog_initialization_result.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/background_device_control_providers.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/services/waveform_usage_log_service.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_product_page.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/models/resonance_motor.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_motor_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/device/application/control/device_control_providers.dart';
import 'package:omao_app/features/device/application/providers/device_binding_providers.dart';
import 'package:omao_app/features/device/application/control/device_feature_signal_output.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/device/data/device_binding_repository_impl.dart';
import 'package:omao_app/features/resonance/application/services/signal_sync_service.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/resonance/presentation/widgets/player_bottom_device_panel.dart';
import 'package:omao_app/shared/widgets/scaling_slider.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';
import '../../../support/ready_preset_output_fixture.dart';

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  testWidgets('controller.resonance.preset-state.controller-to-player-panel', (
    tester,
  ) async {
    final harness = _CrossSurfaceHarness();
    _registerHarnessTearDown(tester, harness);
    await _setSurfaceSize(tester);

    await harness.pumpController(tester);
    await tester.pump();
    _activatePreset(harness, swingIntensity: 66, vibrationIntensity: 33);
    await tester.pump();

    expect(find.text(harness.swingA.name), findsOneWidget);
    expect(find.text(harness.vibrationA.name), findsOneWidget);
    expect(harness.modeState, SignalMode.preset);
    expect(harness.player.isPlaying, isTrue);

    await harness.pumpPlayerPanel(tester);
    await _openDevicePanel(tester);

    expect(find.text(harness.swingA.name), findsOneWidget);
    expect(find.text(harness.vibrationA.name), findsOneWidget);
    expect(find.text('OMAO-ONE 摇摆'), findsOneWidget);
    expect(find.text('OMAO-ONE 震动'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('resonance.player.preset.one-swing.strength'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier(
        'resonance.player.preset.one-vibration.strength',
      ),
      findsOneWidget,
    );
    expect(_strengthLabels(tester), ['中', '弱']);
    expect(harness.modeState, SignalMode.preset);
    expect(harness.arbitrator.authorizedSource, isNull);
    expect(harness.player.isPlaying, isTrue);
    expect(harness.controllerState.swingIntensity, 66);
    expect(harness.controllerState.vibrationIntensity, 33);
    await harness.stopOutput(tester);
  });

  testWidgets('controller.resonance.preset-state.player-panel-to-controller', (
    tester,
  ) async {
    final harness = _CrossSurfaceHarness(includeSecondaryFavorites: true);
    _registerHarnessTearDown(tester, harness);
    await _setSurfaceSize(tester);

    await harness.pumpPlayerPanel(tester);
    await _openDevicePanel(tester);
    await _openPresetSelection(tester, harness);

    final swingPreset = find.bySemanticsLabel(harness.swingB.name);
    await tester.ensureVisible(swingPreset);
    tester
        .widget<GestureDetector>(
          find.descendant(
            of: swingPreset,
            matching: find.byType(GestureDetector),
          ),
        )
        .onTap!
        .call();
    await tester.pump();
    final vibrationPreset = find.bySemanticsLabel(harness.vibrationB.name);
    await tester.ensureVisible(vibrationPreset);
    tester
        .widget<GestureDetector>(
          find.descendant(
            of: vibrationPreset,
            matching: find.byType(GestureDetector),
          ),
        )
        .onTap!
        .call();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('完成使用预设'));
    await tester.pumpAndSettle();

    await _setStrength(tester, sliderIndex: 0, valueIndex: 3);
    await _setStrength(tester, sliderIndex: 1, valueIndex: 2);
    await tester.pump();

    expect(harness.controllerState.selectedSwingWaveform, harness.swingB);
    expect(
      harness.controllerState.selectedVibrationWaveform,
      harness.vibrationB,
    );
    expect(harness.controllerState.swingIntensity, 100);
    expect(harness.controllerState.vibrationIntensity, 66);
    expect(harness.modeState, SignalMode.preset);

    await harness.pumpController(tester);
    await tester.pump();

    expect(harness.controllerState.selectedSwingWaveform, harness.swingB);
    expect(
      harness.controllerState.selectedVibrationWaveform,
      harness.vibrationB,
    );
    expect(harness.controllerState.swingIntensity, 100);
    expect(harness.controllerState.vibrationIntensity, 66);
    expect(harness.player.swingWaveform, harness.swingB);
    expect(harness.player.vibrationWaveform, harness.vibrationB);
    expect(harness.player.isPlaying, isTrue);
    await harness.stopOutput(tester);
  });

  testWidgets('controller.resonance.preset-candidates.matches-favorite-slots', (
    tester,
  ) async {
    final harness = _CrossSurfaceHarness();
    _registerHarnessTearDown(tester, harness);
    await _setSurfaceSize(tester);

    await harness.pumpPlayerPanel(tester);
    await _openDevicePanel(tester);
    await _openPresetSelection(tester, harness);

    expect(find.text(harness.swingA.name), findsAtLeastNWidgets(1));
    expect(find.text(harness.vibrationA.name), findsAtLeastNWidgets(1));
    expect(find.text(harness.swingB.name), findsNothing);
    expect(find.text(harness.vibrationB.name), findsNothing);
    await harness.stopOutput(tester);
  });

  testWidgets('controller.resonance.preset-state.channels-remain-independent', (
    tester,
  ) async {
    final harness = _CrossSurfaceHarness();
    _registerHarnessTearDown(tester, harness);
    await _setSurfaceSize(tester);

    await harness.pumpPlayerPanel(tester);
    await _openDevicePanel(tester);
    _activatePreset(harness, swingIntensity: 33, vibrationIntensity: 66);
    await tester.pump();

    await _setStrength(tester, sliderIndex: 0, valueIndex: 3);
    await tester.pump();

    expect(harness.controllerState.swingIntensity, 100);
    expect(harness.controllerState.vibrationIntensity, 66);
    expect(harness.controllerState.selectedSwingWaveform, harness.swingA);
    expect(
      harness.controllerState.selectedVibrationWaveform,
      harness.vibrationA,
    );
    expect(harness.player.swingWaveform, harness.swingA);
    expect(harness.player.vibrationWaveform, harness.vibrationA);

    await harness.pumpController(tester);
    await tester.pump();
    await harness.stopOutput(tester);
  });

  testWidgets('resonance.player.active-one-motors.render-in-sync-controls', (
    tester,
  ) async {
    final harness = _CrossSurfaceHarness();
    _registerHarnessTearDown(tester, harness);
    await _setSurfaceSize(tester);

    await harness.pumpPlayerPanel(tester);
    await _openDevicePanel(tester);
    await harness.container
        .read(signalModeNotifierProvider.notifier)
        .setMode(SignalMode.resonance);
    await tester.pumpAndSettle();

    expect(harness.modeState, SignalMode.resonance);
    expect(find.text('OMAO-ONE 摇摆'), findsOneWidget);
    expect(find.text('OMAO-ONE 震动'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier(
        'resonance.player.resonance.one-swing.strength',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier(
        'resonance.player.resonance.one-vibration.strength',
      ),
      findsOneWidget,
    );
    await harness.stopOutput(tester);
  });

  testWidgets(
    'resonance.player.active-mio-motor.uses-independent-preset-controls',
    (tester) async {
      final harness = _CrossSurfaceHarness(
        motorDescriptors: const [
          ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
        ],
      );
      _registerHarnessTearDown(tester, harness);
      await _setSurfaceSize(tester);

      await harness.pumpPlayerPanel(tester);
      await _openDevicePanel(tester);
      await harness.container
          .read(signalModeNotifierProvider.notifier)
          .setMode(SignalMode.resonance);
      await tester.pumpAndSettle();

      expect(harness.modeState, SignalMode.resonance);
      expect(find.text('OMAO-MIO 吮吸'), findsOneWidget);
      expect(find.text('OMAO-ONE 摇摆'), findsNothing);
      expect(find.byType(ScalingSlider), findsOneWidget);
      expect(
        find.bySemanticsIdentifier(
          'resonance.player.resonance.mio-suction.strength',
        ),
        findsOneWidget,
      );

      harness.manager.payloads.clear();
      await _setStrength(tester, sliderIndex: 0, valueIndex: 3);
      await tester.pump();
      // This cross-surface fixture deliberately has no ready Device target;
      // the UI must not retain an output intent in that unavailable state.
      expect(
        harness.container.read(resonanceIntensityNotifierProvider).vibration,
        0,
      );
      expect(
        harness.container.read(mioSuctionPresetNotifierProvider).intensity,
        0,
      );
      expect(harness.controllerState.swingIntensity, 0);
      expect(harness.controllerState.vibrationIntensity, 0);
      expect(harness.player.isPlaying, isFalse);
      expect(harness.manager.payloads, isEmpty);

      await harness.container
          .read(signalModeNotifierProvider.notifier)
          .setMode(SignalMode.preset);
      await tester.pumpAndSettle();

      expect(harness.modeState, SignalMode.preset);
      expect(find.text('默认吮吸'), findsOneWidget);
      expect(find.text('OMAO-MIO 吮吸'), findsOneWidget);
      expect(find.byType(ScalingSlider), findsOneWidget);
      await _openPresetSelection(tester, harness);
      harness.manager.payloads.clear();
      final rhythmPreset = find.bySemanticsLabel('律动吮吸');
      await tester.ensureVisible(rhythmPreset);
      tester
          .widget<GestureDetector>(
            find.descendant(
              of: rhythmPreset,
              matching: find.byType(GestureDetector),
            ),
          )
          .onTap!
          .call();
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('完成使用预设'));
      await tester.pumpAndSettle();

      expect(
        harness.container
            .read(mioSuctionPresetNotifierProvider)
            .selectedPresetId,
        'mio.suction.rhythm',
      );
      expect(harness.controllerState.swingIntensity, 0);
      expect(harness.controllerState.vibrationIntensity, 0);
      expect(harness.player.isPlaying, isFalse);
      expect(harness.manager.payloads, isEmpty);
      await harness.stopOutput(tester);
    },
  );

  testWidgets(
    'resonance.player.active-product-motors.preset-picker-renders-every-motor',
    (tester) async {
      final harness = _CrossSurfaceHarness(
        includeSecondaryFavorites: true,
        motorDescriptors: const [
          ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
          ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
          ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
        ],
      );
      _registerHarnessTearDown(tester, harness);
      await _setSurfaceSize(tester);

      await harness.pumpPlayerPanel(tester);
      await _openDevicePanel(tester);
      await _openPresetSelection(tester, harness);

      expect(find.text('OMAO-ONE 摇摆预设'), findsOneWidget);
      expect(find.text('OMAO-ONE 震动预设'), findsOneWidget);
      final mioHeading = find.text('OMAO-MIO 吮吸预设');
      await tester.scrollUntilVisible(
        mioHeading,
        160,
        scrollable: find.byType(Scrollable).last,
      );
      expect(mioHeading, findsOneWidget);

      final rhythmPreset = find.bySemanticsLabel('律动吮吸');
      await tester.ensureVisible(rhythmPreset);
      tester
          .widget<GestureDetector>(
            find.descendant(
              of: rhythmPreset,
              matching: find.byType(GestureDetector),
            ),
          )
          .onTap!
          .call();
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('完成使用预设'));
      await tester.pumpAndSettle();

      expect(
        harness.container
            .read(mioSuctionPresetNotifierProvider)
            .selectedPresetId,
        'mio.suction.rhythm',
      );
      expect(harness.controllerState.selectedSwingWaveform, harness.swingA);
      expect(
        harness.controllerState.selectedVibrationWaveform,
        harness.vibrationA,
      );
      await harness.stopOutput(tester);
    },
  );

  testWidgets(
    'resonance.player.preset-picker.rejects-new-unselected-active-motor',
    (tester) async {
      final harness = _CrossSurfaceHarness(
        motorDescriptors: const [
          ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
        ],
      );
      _registerHarnessTearDown(tester, harness);
      await _setSurfaceSize(tester);

      await harness.pumpPlayerPanel(tester);
      await _openDevicePanel(tester);
      await _openPresetSelection(tester, harness);

      harness.setActiveMotors(const [
        ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
        ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
        ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
      ]);
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('完成使用预设'));
      await tester.pump();

      expect(find.bySemanticsLabel('完成使用预设'), findsOneWidget);
      expect(
        harness.container
            .read(mioSuctionPresetNotifierProvider)
            .selectedPresetId,
        'mio.suction.default',
      );
      await harness.stopOutput(tester);
    },
  );

  testWidgets(
    'resonance.player.preset-picker.rejects-when-no-active-motor-remains',
    (tester) async {
      final harness = _CrossSurfaceHarness(
        motorDescriptors: const [
          ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
        ],
      );
      _registerHarnessTearDown(tester, harness);
      await _setSurfaceSize(tester);

      await harness.pumpPlayerPanel(tester);
      await _openDevicePanel(tester);
      await _openPresetSelection(tester, harness);

      harness.setActiveMotors(const []);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('完成使用预设'));
      await tester.pump();

      expect(find.bySemanticsLabel('完成使用预设'), findsOneWidget);
      expect(
        harness.container
            .read(mioSuctionPresetNotifierProvider)
            .selectedPresetId,
        'mio.suction.default',
      );
      await harness.stopOutput(tester);
    },
  );

  testWidgets(
    'controller.resonance.preset-state.cross-surface-observation-preserves-state-without-ready-target',
    (tester) async {
      final harness = _CrossSurfaceHarness();
      _registerHarnessTearDown(tester, harness);
      await _setSurfaceSize(tester);

      await harness.pumpController(tester);
      await tester.pump();
      _activatePreset(harness, swingIntensity: 66, vibrationIntensity: 33);
      await tester.pump(const Duration(milliseconds: 220));
      harness.manager.payloads.clear();

      await harness.pumpPlayerPanel(tester);
      await _openDevicePanel(tester);
      await tester.pump(const Duration(milliseconds: 300));

      expect(harness.modeState, SignalMode.preset);
      expect(harness.arbitrator.authorizedSource, isNull);
      expect(harness.controllerState.selectedSwingWaveform, harness.swingA);
      expect(
        harness.controllerState.selectedVibrationWaveform,
        harness.vibrationA,
      );
      expect(harness.controllerState.swingIntensity, 66);
      expect(harness.controllerState.vibrationIntensity, 33);
      expect(harness.player.isPlaying, isTrue);
      expect(
        harness.manager.payloads.where(_isIdlePayload),
        isEmpty,
        reason: '跨页面查看预设不应触发模式切换停止包',
      );
      await harness.stopOutput(tester);
    },
  );
}

Future<void> _setSurfaceSize(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(430, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void _registerHarnessTearDown(
  WidgetTester tester,
  _CrossSurfaceHarness harness,
) {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await harness.dispose();
  });
}

void _activatePreset(
  _CrossSurfaceHarness harness, {
  required int swingIntensity,
  required int vibrationIntensity,
}) {
  final mode = harness.container.read(signalModeNotifierProvider.notifier);
  expect(mode.setPresetSwingIntensity(swingIntensity), isTrue);
  expect(mode.setPresetVibrationIntensity(vibrationIntensity), isTrue);
}

Future<void> _openDevicePanel(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('展开设备控制'));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _openPresetSelection(
  WidgetTester tester,
  _CrossSurfaceHarness harness,
) async {
  await harness.container
      .read(signalModeNotifierProvider.notifier)
      .setMode(SignalMode.preset);
  await tester.pump();
  final switchPreset = find.bySemanticsLabel('切换预设').first;
  await tester.ensureVisible(switchPreset);
  await tester.drag(
    find.descendant(
      of: find.byType(PlayerBottomDevicePanel),
      matching: find.byType(SingleChildScrollView),
    ),
    const Offset(0, -220),
  );
  await tester.pump();
  final switchTap = find.descendant(
    of: switchPreset,
    matching: find.byType(GestureDetector),
  );
  expect(switchTap, findsOneWidget);
  tester.widget<GestureDetector>(switchTap).onTap!.call();
  await tester.pumpAndSettle();
}

List<String?> _strengthLabels(WidgetTester tester) => [
  for (final slider in find.byType(ScalingSlider).evaluate())
    tester.getSemantics(find.byWidget(slider.widget)).value,
];

Future<void> _setStrength(
  WidgetTester tester, {
  required int sliderIndex,
  required int valueIndex,
}) async {
  final slider = find.byType(Slider).at(sliderIndex);
  tester.widget<Slider>(slider).onChanged!.call(valueIndex.toDouble());
  await tester.pump();
}

bool _isIdlePayload(String payload) =>
    payload.length >= 6 && payload.substring(0, 6) == '000000';

class _CrossSurfaceHarness {
  _CrossSurfaceHarness({
    this.includeSecondaryFavorites = false,
    List<ResonanceMotorDescriptor>? motorDescriptors,
  }) : activeMotors =
           motorDescriptors ??
           const [
             ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
             ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
           ],
       manager = _RecordingBleConnectionManager() {
    database = resources.own(TestDatabase(), (database) => database.close());
    resources.own(manager, (manager) => manager.dispose());
    repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    resources.own(arbitrator, (arbitrator) => arbitrator.dispose());
    arbitrator.activateSessionOutput();
    presetOutput = ReadyPresetOutputFixture(
      logicalDeviceId: 'cross-surface-one',
      connectionSessionId: 1,
    );
    player = presetOutput.player;
    resources.own(player, (player) => player.dispose());
    sync = _NoopSignalSyncService(arbitrator);
    apiClient = _NoRemoteConfigApiClient();
    runtimeMotorDescriptors = StateProvider<List<ResonanceMotorDescriptor>>(
      (ref) => activeMotors,
    );
    container = resources.providerContainer(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        deviceBindingRepositoryProvider.overrideWithValue(
          DeviceBindingRepositoryImpl(database.db.userDao),
        ),
        // ControllerScreen now deliberately waits for catalog initialization
        // before reading the waveform/slot providers. This harness supplies
        // in-memory, already healthy configuration, so mirror that completed
        // prerequisite instead of opening a real per-user database.
        controllerCatalogInitializationProvider.overrideWith(
          (ref) async => const ControllerCatalogInitializationSucceeded(
            authoritySource: OfficialCatalogAuthoritySource.bundled,
            authorityRevision: 1,
            authorityHash: 'cross-surface-test-catalog',
            readRefreshRevision: 1,
          ),
        ),
        waveformsProvider.overrideWith(
          (ref) async => [swingA, vibrationA, swingB, vibrationB],
        ),
        favoriteSlotsProvider.overrideWith(
          (ref) async => [
            FavoriteSlot(
              channel: WaveformChannel.swing,
              page: 0,
              index: 0,
              waveformId: swingA.id,
            ),
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 0,
              index: 0,
              waveformId: vibrationA.id,
            ),
            if (includeSecondaryFavorites)
              FavoriteSlot(
                channel: WaveformChannel.swing,
                page: 0,
                index: 1,
                waveformId: swingB.id,
              ),
            if (includeSecondaryFavorites)
              FavoriteSlot(
                channel: WaveformChannel.vibration,
                page: 0,
                index: 1,
                waveformId: vibrationB.id,
              ),
          ],
        ),
        oneControllerPresetCandidatesProvider.overrideWith(
          (ref) async => ControllerPresetCandidates(
            swingSlots: [
              _slot(swingA, WaveformChannel.swing, 0),
              if (includeSecondaryFavorites)
                _slot(swingB, WaveformChannel.swing, 1),
            ],
            vibrationSlots: [
              _slot(vibrationA, WaveformChannel.vibration, 0),
              if (includeSecondaryFavorites)
                _slot(vibrationB, WaveformChannel.vibration, 1),
            ],
          ),
        ),
        backgroundDeviceControlBridgeProvider.overrideWithValue(
          _NoopBackgroundDeviceControlBridge(),
        ),
        bleSignalArbitratorProvider.overrideWithValue(arbitrator),
        waveformPlayerServiceProvider.overrideWithValue(player),
        controllerPresetOutputParticipantProvider.overrideWithValue(
          presetOutput.participant,
        ),
        signalSyncServiceProvider.overrideWithValue(sync),
        apiClientProvider.overrideWithValue(apiClient),
        waveformUsageLogServiceProvider.overrideWithValue(
          WaveformUsageLogService(repository: repository, apiClient: apiClient),
        ),
        activeResonanceMotorsProvider.overrideWith(
          (ref) => ref.watch(runtimeMotorDescriptors),
        ),
        playerStateNotifierProvider.overrideWith(_TestPlayerStateNotifier.new),
      ],
    );
    // 模拟认证完成后的用户会话；预设输出默认在匿名状态下关闭。
    container.read(sessionLifecycleProvider).beginSession('test-user');
    container.read(signalModeNotifierProvider.notifier).activateSessionOutput();
  }

  final TestResources resources = TestResources();
  late final TestDatabase database;
  final bool includeSecondaryFavorites;
  final List<ResonanceMotorDescriptor> activeMotors;
  late final StateProvider<List<ResonanceMotorDescriptor>>
  runtimeMotorDescriptors;
  final _RecordingBleConnectionManager manager;
  late final ControllerRepositoryImpl repository;
  late final BleSignalArbitrator arbitrator;
  late final WaveformPlayerService player;
  late final ReadyPresetOutputFixture presetOutput;
  late final _NoopSignalSyncService sync;
  late final _NoRemoteConfigApiClient apiClient;
  late final ProviderContainer container;

  final swingA = _waveform(
    id: 1001,
    name: '控制器摇摆预设',
    channel: WaveformChannel.swing,
  );
  final vibrationA = _waveform(
    id: 1002,
    name: '控制器震动预设',
    channel: WaveformChannel.vibration,
  );
  final swingB = _waveform(
    id: 1003,
    name: '共鸣摇摆预设',
    channel: WaveformChannel.swing,
  );
  final vibrationB = _waveform(
    id: 1004,
    name: '共鸣震动预设',
    channel: WaveformChannel.vibration,
  );

  SignalMode get modeState => container.read(signalModeNotifierProvider);

  void setActiveMotors(List<ResonanceMotorDescriptor> motors) {
    container.read(runtimeMotorDescriptors.notifier).state = motors;
  }

  OneControllerUiState get controllerState =>
      container.read(oneControllerStateNotifierProvider);

  Future<void> pumpController(WidgetTester tester) => tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: ControllerScreen(
          products: const [ControllerProduct.omaoOne],
          productPageBuilder:
              (_, product) => ControllerProductPage(product: product),
          connectDevicePageBuilder: (_) => const SizedBox(),
        ),
      ),
    ),
  );

  Future<void> pumpPlayerPanel(WidgetTester tester) => tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: PlayerBottomDevicePanel(
            playerTokens: AppearanceTokenCatalog.player(
              AppAppearanceMode.light,
            ),
            appearanceMode: AppAppearanceMode.light,
            hasEntry: true,
            isDeviceConnected: true,
          ),
        ),
      ),
    ),
  );

  Future<void> stopOutput(WidgetTester tester) async {
    player.stop();
    await arbitrator.stopAllOutput();
    await tester.pump();
  }

  Future<void> dispose() async {
    player.stop();
    await arbitrator.stopAllOutput();
    await resources.dispose();
  }
}

Waveform _waveform({
  required int id,
  required String name,
  required WaveformChannel channel,
}) => Waveform(
  id: id,
  waveformKey: 'custom:$id',
  name: name,
  channel: channel,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  durationMs: 1000,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
);

ResolvedFavoriteSlotPreset _slot(
  Waveform waveform,
  WaveformChannel channel,
  int index,
) => ResolvedFavoriteSlotPreset(
  slot: FavoriteSlot(
    channel: channel,
    page: 0,
    index: index,
    waveformId: waveform.id,
  ),
  waveform: waveform,
);

class _NoopSignalSyncService extends SignalSyncService {
  _NoopSignalSyncService(BleSignalArbitrator _)
    : super(
        output: const _NoopResonanceOutput(),
        getPosition: () => Duration.zero,
      );

  @override
  void stop() {}
}

class _NoopResonanceOutput implements DeviceFeatureSignalOutput {
  const _NoopResonanceOutput();

  @override
  DeviceOutputProducerId get producer => DeviceOutputProducerId('test');

  @override
  DeviceSignalControlTarget get target => const DeviceSignalControlTarget(
    logicalDeviceId: 'test',
    connectionSessionId: 1,
  );

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

class _TestPlayerStateNotifier extends PlayerStateNotifier {
  @override
  PlayerState build() => const PlayerState();
}

class _NoRemoteConfigApiClient extends ApiClient {
  _NoRemoteConfigApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async => const {};
}

class _NoopBackgroundDeviceControlBridge extends BackgroundDeviceControlBridge {
  @override
  Stream<BackgroundControlNativeAction> get actionStream =>
      const Stream.empty();

  @override
  Future<void> hideFloatingWindow() async {}

  @override
  void dispose() {}
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  final _states = StreamController<BleConnectionState>.broadcast();
  final payloads = <String>[];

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
  }) async {
    payloads.add(
      output.payload
          .map((byte) => byte.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(),
    );
    return true;
  }

  @override
  Future<void> dispose() => _states.close();
}
