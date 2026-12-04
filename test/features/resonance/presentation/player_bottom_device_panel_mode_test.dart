import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_mode.dart';
import 'package:omao_app/core/theme/appearance/appearance_tokens.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/resonance/application/models/resonance_motor.dart';
import 'package:omao_app/features/resonance/application/models/resonance_motor_preset.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_motor_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/resonance/presentation/widgets/player_bottom_device_panel.dart';

void main() {
  testWidgets(
    'resonance.player.controls.exposes-synchronous-and-preset-modes',
    (tester) async {
      final container = await _pumpPanel(tester);
      addTearDown(container.dispose);

      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
      );
      await tester.pumpAndSettle();

      expect(
        find.bySemanticsIdentifier('resonance.player.mode.resonance'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsIdentifier('resonance.player.mode.preset'),
        findsOneWidget,
      );
    },
  );

  testWidgets('resonance.player.controls.selects-synchronous-mode', (
    tester,
  ) async {
    final container = await _pumpPanel(tester);
    addTearDown(container.dispose);

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.mode.resonance'),
    );
    await tester.pumpAndSettle();

    expect(
      container.read(resonanceControlModeProvider),
      ResonanceControlMode.resonance,
    );
    expect(
      find.bySemanticsIdentifier(
        'resonance.player.resonance.one-swing.strength',
      ),
      findsOneWidget,
    );
  });

  testWidgets('resonance.player.synchronous-strength-requires-output-grant', (
    tester,
  ) async {
    final container = await _pumpPanel(tester);
    addTearDown(container.dispose);
    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();

    final slider = find.bySemanticsIdentifier(
      'resonance.player.resonance.one-swing.strength',
    );
    expect(
      tester.getSemantics(slider).flagsCollection.isEnabled,
      Tristate.isFalse,
    );
    await tester.tap(slider, warnIfMissed: false);
    await tester.pump();
    expect(container.read(resonanceIntensityNotifierProvider).swing, 0);
  });

  testWidgets(
    'resonance.player.synchronous-strength-enables-only-after-source-grant',
    (tester) async {
      final container = await _pumpPanel(
        tester,
        additionalOverrides: [
          resonanceGrantedProductsProvider.overrideWith(
            (ref) => Stream<Set<OmaoProductId>>.value({OmaoProductId.omaoOne}),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.resonance;

      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
      );
      await tester.pumpAndSettle();

      final slider = find.bySemanticsIdentifier(
        'resonance.player.resonance.one-swing.strength',
      );
      expect(
        tester.getSemantics(slider).flagsCollection.isEnabled,
        Tristate.isTrue,
      );
    },
  );

  testWidgets(
    'resonance.player.synchronous-mode.clears-controller-preset-strengths',
    (tester) async {
      final container = await _pumpPanel(
        tester,
        additionalOverrides: [
          oneControllerStateNotifierProvider.overrideWith(
            _PresetOneControllerStateNotifier.new,
          ),
          mioControllerStateNotifierProvider.overrideWith(
            _PresetMioControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.mode.resonance'),
      );
      await tester.pumpAndSettle();

      final one = container.read(oneControllerStateNotifierProvider);
      final mio = container.read(mioControllerStateNotifierProvider);
      expect(one.swingIntensity, 0);
      expect(one.vibrationIntensity, 0);
      expect(mio.intensity, 0);
    },
  );

  testWidgets(
    'resonance.player.synchronous-mode.waits-for-controller-handoff',
    (tester) async {
      final oneHandoff = Completer<void>();
      final mioHandoff = Completer<void>();
      _BlockingOneControllerStateNotifier.handoff = oneHandoff;
      _BlockingMioControllerStateNotifier.handoff = mioHandoff;
      addTearDown(() {
        _BlockingOneControllerStateNotifier.handoff = null;
        _BlockingMioControllerStateNotifier.handoff = null;
      });
      final container = await _pumpPanel(
        tester,
        additionalOverrides: [
          oneControllerStateNotifierProvider.overrideWith(
            _BlockingOneControllerStateNotifier.new,
          ),
          mioControllerStateNotifierProvider.overrideWith(
            _BlockingMioControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.preset;

      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.mode.resonance'),
      );
      await tester.pump();

      expect(
        container.read(resonanceControlModeProvider),
        ResonanceControlMode.preset,
      );

      oneHandoff.complete();
      mioHandoff.complete();
      await tester.pumpAndSettle();

      expect(
        container.read(resonanceControlModeProvider),
        ResonanceControlMode.resonance,
      );
    },
  );

  testWidgets(
    'resonance.player.synchronous-mode.waits-for-output-target-readiness',
    (tester) async {
      final container = await _pumpPanel(
        tester,
        additionalOverrides: _outputStoppingOverrides(),
      );
      addTearDown(container.dispose);
      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.preset;

      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.mode.resonance'),
      );
      await tester.pump();

      expect(
        container.read(resonanceControlModeProvider),
        ResonanceControlMode.preset,
      );
      expect(find.text('正在切换同步共鸣…'), findsOneWidget);

      container.read(_outputTargetReadyProvider.notifier).state = true;
      await tester.pump(const Duration(milliseconds: 25));
      await tester.pumpAndSettle();

      expect(
        container.read(resonanceControlModeProvider),
        ResonanceControlMode.resonance,
      );
      expect(find.text('正在切换同步共鸣…'), findsNothing);
    },
  );

  testWidgets(
    'resonance.player.synchronous-mode.readiness-timeout-stays-preset',
    (tester) async {
      final container = await _pumpPanel(
        tester,
        additionalOverrides: _outputStoppingOverrides(),
      );
      addTearDown(container.dispose);
      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.preset;

      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.player.mode.resonance'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(
        container.read(resonanceControlModeProvider),
        ResonanceControlMode.preset,
      );
      expect(find.text('设备正在停止预设，请稍后重试'), findsOneWidget);
    },
  );

  testWidgets('resonance.player.preset.opens-strength-controls-before-picker', (
    tester,
  ) async {
    final container = await _pumpPanel(tester);
    addTearDown(container.dispose);

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.mode.preset'),
    );
    await tester.pumpAndSettle();

    expect(
      container.read(resonanceControlModeProvider),
      ResonanceControlMode.preset,
    );
    expect(
      find.bySemanticsIdentifier('resonance.player.preset.one-swing.strength'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('resonance.player.preset.one-swing.switch'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('resonance.player.preset.done'),
      findsNothing,
    );
  });

  testWidgets('resonance.player.preset.clears-synchronous-strengths', (
    tester,
  ) async {
    final container = await _pumpPanel(tester);
    addTearDown(container.dispose);
    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;
    container.read(resonanceIntensityNotifierProvider.notifier)
      ..setSwingIntensity(33)
      ..setVibrationIntensity(66)
      ..setMioSuctionIntensity(100);

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.mode.preset'),
    );
    await tester.pumpAndSettle();

    expect(container.read(resonanceIntensityNotifierProvider), (
      swing: 0,
      vibration: 0,
      mioSuction: 0,
    ));
  });

  testWidgets('resonance.player.preset.picks-one-motor-independently', (
    tester,
  ) async {
    final container = await _pumpPanel(
      tester,
      controls: const [
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
          candidates: [
            ResonanceMotorPreset(id: 'controller:1', name: '摇摆一'),
            ResonanceMotorPreset(id: 'controller:2', name: '摇摆二'),
          ],
          selectedPresetId: 'controller:1',
          intensity: 33,
          isOutputImplemented: true,
        ),
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
          candidates: [ResonanceMotorPreset(id: 'vibration-1', name: '震动一')],
          selectedPresetId: 'vibration-1',
          intensity: 66,
          isOutputImplemented: true,
        ),
      ],
      additionalOverrides: [
        oneControllerPresetCandidatesProvider.overrideWith(
          (ref) async => _oneCandidates(),
        ),
        oneControllerStateNotifierProvider.overrideWith(
          _RecordingOneControllerStateNotifier.new,
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(oneControllerPresetCandidatesProvider.future);
    final oneControllerSubscription = container.listen(
      oneControllerStateNotifierProvider,
      (_, __) {},
    );
    addTearDown(oneControllerSubscription.close);

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.mode.preset'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.preset.one-swing.switch'),
    );
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsIdentifier(
        'resonance.player.preset.one-swing.controller:2',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier(
        'resonance.player.preset.one-vibration.vibration-1',
      ),
      findsNothing,
    );
    await tester.tap(
      find.bySemanticsIdentifier(
        'resonance.player.preset.one-swing.controller:2',
      ),
    );
    await tester.pump();
    expect(
      tester
          .getSemantics(
            find.bySemanticsIdentifier(
              'resonance.player.preset.one-swing.controller:2',
            ),
          )
          .flagsCollection
          .isSelected,
      Tristate.isTrue,
    );
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.preset.done'),
    );
    await tester.pump();

    expect(
      container
          .read(oneControllerStateNotifierProvider)
          .selectedSwingWaveform
          ?.waveformKey,
      'swing-2',
    );
  });

  testWidgets('resonance.player.preset.picks-one-vibration-independently', (
    tester,
  ) async {
    final container = await _pumpPanel(
      tester,
      controls: const [
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
          candidates: [
            ResonanceMotorPreset(id: 'controller:3', name: '震动一'),
            ResonanceMotorPreset(id: 'controller:4', name: '震动二'),
          ],
          selectedPresetId: 'controller:3',
          intensity: 66,
          isOutputImplemented: true,
        ),
      ],
      additionalOverrides: [
        oneControllerPresetCandidatesProvider.overrideWith(
          (ref) async => _oneCandidates(),
        ),
        oneControllerStateNotifierProvider.overrideWith(
          _RecordingOneControllerStateNotifier.new,
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(oneControllerPresetCandidatesProvider.future);
    final oneControllerSubscription = container.listen(
      oneControllerStateNotifierProvider,
      (_, __) {},
    );
    addTearDown(oneControllerSubscription.close);

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.mode.preset'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier(
        'resonance.player.preset.one-vibration.switch',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier(
        'resonance.player.preset.one-vibration.controller:4',
      ),
    );
    await tester.pump();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.preset.done'),
    );
    await tester.pump();

    expect(
      container
          .read(oneControllerStateNotifierProvider)
          .selectedVibrationWaveform
          ?.waveformKey,
      'vibration-2',
    );
  });

  testWidgets('resonance.player.preset.picks-mio-motor-independently', (
    tester,
  ) async {
    final container = await _pumpPanel(
      tester,
      controls: const [
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
          candidates: [ResonanceMotorPreset(id: 'swing-1', name: '摇摆一')],
          selectedPresetId: 'swing-1',
          intensity: 33,
          isOutputImplemented: true,
        ),
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
          candidates: [
            ResonanceMotorPreset(id: 'mio-1', name: '吮吸一'),
            ResonanceMotorPreset(id: 'mio-2', name: '吮吸二'),
          ],
          selectedPresetId: 'mio-1',
          intensity: 66,
          isOutputImplemented: true,
        ),
      ],
      additionalOverrides: [
        mioControllerStateNotifierProvider.overrideWith(
          _RecordingMioControllerStateNotifier.new,
        ),
      ],
    );
    addTearDown(container.dispose);
    final mioControllerSubscription = container.listen(
      mioControllerStateNotifierProvider,
      (_, __) {},
    );
    addTearDown(mioControllerSubscription.close);

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.mode.preset'),
    );
    await tester.pumpAndSettle();
    final mioPresetSwitch = find.bySemanticsIdentifier(
      'resonance.player.preset.mio-suction.switch',
    );
    await tester.ensureVisible(mioPresetSwitch);
    await tester.tap(mioPresetSwitch);
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsIdentifier('resonance.player.preset.mio-suction.mio-2'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('resonance.player.preset.one-swing.swing-1'),
      findsNothing,
    );
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.preset.mio-suction.mio-2'),
    );
    await tester.pump();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.preset.done'),
    );
    await tester.pumpAndSettle();

    expect(
      container.read(mioControllerStateNotifierProvider).selectedPresetId,
      'mio-2',
    );
  });

  testWidgets('resonance.player.controls.shows-connected-product-motors', (
    tester,
  ) async {
    final container = await _pumpPanel(
      tester,
      controls: const [
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
          candidates: [ResonanceMotorPreset(id: 'swing-1', name: '摇摆一')],
          selectedPresetId: 'swing-1',
          intensity: 33,
          isOutputImplemented: true,
        ),
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
          candidates: [ResonanceMotorPreset(id: 'vibration-1', name: '震动一')],
          selectedPresetId: 'vibration-1',
          intensity: 66,
          isOutputImplemented: true,
        ),
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
          candidates: [ResonanceMotorPreset(id: 'mio-1', name: '吮吸一')],
          selectedPresetId: 'mio-1',
          intensity: 100,
          isOutputImplemented: true,
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();

    expect(find.text('ONE-摇摆'), findsOneWidget);
    expect(find.text('ONE-震动'), findsOneWidget);
    expect(find.text('MIO-吮吸'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier(
        'resonance.player.resonance.mio-suction.strength',
      ),
      findsOneWidget,
    );
  });

  testWidgets('resonance.player.controls.shows-only-one-motors', (
    tester,
  ) async {
    final container = await _pumpPanel(
      tester,
      controls: const [
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
          candidates: [ResonanceMotorPreset(id: 'swing-1', name: '摇摆一')],
          selectedPresetId: 'swing-1',
          intensity: 33,
          isOutputImplemented: true,
        ),
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
          candidates: [ResonanceMotorPreset(id: 'vibration-1', name: '震动一')],
          selectedPresetId: 'vibration-1',
          intensity: 66,
          isOutputImplemented: true,
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();

    expect(find.text('ONE-摇摆'), findsOneWidget);
    expect(find.text('ONE-震动'), findsOneWidget);
    expect(find.text('MIO-吮吸'), findsNothing);
  });

  testWidgets('resonance.player.controls.shows-only-mio-motor', (tester) async {
    final container = await _pumpPanel(
      tester,
      controls: const [
        ResonanceMotorControlState(
          motor: ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
          candidates: [ResonanceMotorPreset(id: 'mio-1', name: '吮吸一')],
          selectedPresetId: 'mio-1',
          intensity: 100,
          isOutputImplemented: true,
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();

    expect(find.text('MIO-吮吸'), findsOneWidget);
    expect(find.text('ONE-摇摆'), findsNothing);
    expect(find.text('ONE-震动'), findsNothing);
  });

  testWidgets('resonance.player.controls.locks-while-story-controls-output', (
    tester,
  ) async {
    final container = await _pumpPanel(tester);
    addTearDown(container.dispose);
    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.story;

    await tester.tap(
      find.bySemanticsIdentifier('resonance.player.device-panel.toggle'),
    );
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsIdentifier('resonance.player.controls.story-locked'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('resonance.player.mode.resonance'),
      findsNothing,
    );
  });
}

final _outputTargetReadyProvider = StateProvider<bool>((ref) => false);

List<Override> _outputStoppingOverrides() => [
  oneControllerStateNotifierProvider.overrideWith(
    _PresetOneControllerStateNotifier.new,
  ),
  mioControllerStateNotifierProvider.overrideWith(
    _PresetMioControllerStateNotifier.new,
  ),
  deviceConnectionRuntimeCatalogProvider.overrideWithValue(
    const _RuntimeCatalog([
      DeviceRuntimeSnapshot(
        logicalDeviceId: 'one',
        connectionSessionId: 1,
        connectionState: DeviceConnectionState.ready,
        displayName: 'ONE',
        isOutputAvailable: true,
        product: OmaoProductId.omaoOne,
      ),
    ]),
  ),
  deviceTargetProvider.overrideWith((ref, logicalDeviceId) {
    final ready = ref.watch(_outputTargetReadyProvider);
    if (!ready) {
      return const DeviceTargetUnavailable(
        DeviceTargetUnavailableReason.outputStopping,
      );
    }
    return const DeviceTargetAvailable(
      target: DeviceSignalControlTarget(
        logicalDeviceId: 'one',
        connectionSessionId: 1,
      ),
      product: OmaoProductId.omaoOne,
    );
  }),
];

class _RuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  const _RuntimeCatalog(this.devices);

  @override
  final List<DeviceRuntimeSnapshot> devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices => devices;

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) =>
      devices
          .where((device) => device.logicalDeviceId == logicalDeviceId)
          .firstOrNull;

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

Future<ProviderContainer> _pumpPanel(
  WidgetTester tester, {
  List<ResonanceMotorControlState>? controls,
  List<Override> additionalOverrides = const <Override>[],
}) async {
  final container = ProviderContainer(
    overrides: [
      activeResonanceMotorControlsProvider.overrideWithValue(
        AsyncData(
          controls ??
              const [
                ResonanceMotorControlState(
                  motor: ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
                  candidates: [
                    ResonanceMotorPreset(id: 'swing-1', name: '摇摆一'),
                  ],
                  selectedPresetId: 'swing-1',
                  intensity: 33,
                  isOutputImplemented: true,
                ),
              ],
        ),
      ),
      ...additionalOverrides,
    ],
  );
  await tester.pumpWidget(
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
  return container;
}

ControllerPresetCandidates _oneCandidates() {
  const first = Waveform(
    id: 1,
    waveformKey: 'swing-1',
    name: '摇摆一',
    channel: WaveformChannel.swing,
  );
  const second = Waveform(
    id: 2,
    waveformKey: 'swing-2',
    name: '摇摆二',
    channel: WaveformChannel.swing,
  );
  const vibration = Waveform(
    id: 3,
    waveformKey: 'vibration-1',
    name: '震动一',
    channel: WaveformChannel.vibration,
  );
  const secondVibration = Waveform(
    id: 4,
    waveformKey: 'vibration-2',
    name: '震动二',
    channel: WaveformChannel.vibration,
  );
  return ControllerPresetCandidates(
    swingSlots: const [
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 1,
        ),
        waveform: first,
      ),
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 1,
          waveformId: 2,
        ),
        waveform: second,
      ),
    ],
    vibrationSlots: const [
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: 3,
        ),
        waveform: vibration,
      ),
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 1,
          waveformId: 4,
        ),
        waveform: secondVibration,
      ),
    ],
  );
}

class _RecordingOneControllerStateNotifier extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() {
    final candidates = _oneCandidates();
    return OneControllerUiState(
      selectedSwingWaveform: candidates.swing.first,
      selectedVibrationWaveform: candidates.vibration.first,
    );
  }

  @override
  bool selectSwingWaveform(
    Waveform waveform, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    state = state.copyWith(selectedSwingWaveform: waveform);
    return true;
  }

  @override
  bool selectVibrationWaveform(
    Waveform waveform, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    state = state.copyWith(selectedVibrationWaveform: waveform);
    return true;
  }
}

class _RecordingMioControllerStateNotifier extends MioControllerStateNotifier {
  @override
  MioControllerUiState build() => const MioControllerUiState();

  @override
  bool selectPreset(
    String? presetId, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    state = state.copyWith(selectedPresetId: presetId);
    return true;
  }
}

class _PresetOneControllerStateNotifier extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() =>
      const OneControllerUiState(swingIntensity: 33, vibrationIntensity: 66);

  @override
  Future<void> handOffToSynchronousResonance() async {
    state = state.copyWith(swingIntensity: 0, vibrationIntensity: 0);
  }
}

class _PresetMioControllerStateNotifier extends MioControllerStateNotifier {
  @override
  MioControllerUiState build() => const MioControllerUiState(intensity: 100);

  @override
  Future<void> handOffToSynchronousResonance() async {
    state = state.copyWith(intensity: 0);
  }
}

class _BlockingOneControllerStateNotifier extends OneControllerStateNotifier {
  static Completer<void>? handoff;

  @override
  OneControllerUiState build() => const OneControllerUiState();

  @override
  Future<void> handOffToSynchronousResonance() => handoff!.future;
}

class _BlockingMioControllerStateNotifier extends MioControllerStateNotifier {
  static Completer<void>? handoff;

  @override
  MioControllerUiState build() => const MioControllerUiState();

  @override
  Future<void> handOffToSynchronousResonance() => handoff!.future;
}
