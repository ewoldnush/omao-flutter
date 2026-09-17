import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/file_manager.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/data/seeds/controller_seed.dart';
import '../support/data/seeds/resonance_seed.dart';
import '../support/media_fixtures.dart';
import '../support/patrol_extensions.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/semantics_ids.dart';
import '../support/ui/controller_waveform_actions.dart';
import '../support/ui/resonance_actions.dart';

/// 控制器与共鸣设备面板之间的蓝牙控制状态交接。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest(
    'bluetooth.focus.01: controller custom slots are the only preset candidates in the resonance panel',
    ($) async {
      final session = await _startConnectedSession(
        $,
        caseId: 'bluetooth.focus.01',
      );
      final fixture = await _seedOnlySecondPageSecondSlot(session.container);
      session.addCleanup(() async {
        final repository = session.container.read(controllerRepositoryProvider);
        await repository.deleteWaveform(fixture.swing.id);
        await repository.deleteWaveform(fixture.vibration.id);
      });

      await _openController($);
      await _assertOnlySecondSlotInControllerEditor(
        $,
        session.container,
        channel: WaveformChannel.swing,
        expectedName: fixture.swing.name,
      );
      await _assertOnlySecondSlotInControllerEditor(
        $,
        session.container,
        channel: WaveformChannel.vibration,
        expectedName: fixture.vibration.name,
      );

      await _returnToHomeFromController($, session.container);
      await _openPlayablePlayer($, session.container);
      await _expandDevicePanel($);
      await $.tapById(SemanticsIds.resonancePlayerModePreset);
      await $.waitForSemanticsId(
        SemanticsIds.resonancePlayerPresetSwitchFor('swing'),
      );
      await $.tapById(SemanticsIds.resonancePlayerPresetSwitchFor('swing'));

      final expected = {
        SemanticsIds.resonancePlayerPresetRowFor('swing', fixture.swing.id),
        SemanticsIds.resonancePlayerPresetRowFor(
          'vibration',
          fixture.vibration.id,
        ),
      };
      final actual = {
        ...$.semanticsIdsWithPrefix('resonance.player.preset.swing.'),
        ...$.semanticsIdsWithPrefix('resonance.player.preset.vibration.'),
      };
      expect(actual, equals(expected), reason: '共鸣预设候选必须与控制器仅配置的两个槽位逐项一致');
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'bluetooth.focus.02: switching to resonance preserves third-page selections and resets preset strengths',
    ($) async {
      final session = await _startConnectedSession(
        $,
        caseId: 'bluetooth.focus.02',
      );
      await _seedThreePages(session.container);

      await _openController($);
      await ControllerWaveformActions.selectControllerWaveform(
        $,
        session.container,
        channel: 'swing',
        page: 2,
        index: 3,
      );
      await ControllerWaveformActions.selectStrength(
        $,
        session.container,
        SemanticsIds.controllerSwingStrength,
        index: 2,
        expectedValue: '中',
      );
      await ControllerWaveformActions.selectControllerWaveform(
        $,
        session.container,
        channel: 'vibration',
        page: 2,
        index: 3,
      );
      await ControllerWaveformActions.selectStrength(
        $,
        session.container,
        SemanticsIds.controllerVibrationStrength,
        index: 2,
        expectedValue: '中',
      );

      await _returnToHomeFromController($, session.container);
      await _openPlayablePlayer($, session.container);
      await _expandDevicePanel($);
      await $.tapById(SemanticsIds.resonancePlayerModeResonance);
      await _waitForSignalMode(session.container, SignalMode.resonance, $);

      await $.tapById(SemanticsIds.commonBack);
      await $.waitForSemanticsId(SemanticsIds.homeMenuController);
      await $.tapById(SemanticsIds.homeMenuController);
      await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);

      for (final channel in ['swing', 'vibration']) {
        final page = SemanticsIds.controllerWaveformPageFor(channel, 2);
        final item = SemanticsIds.controllerWaveformItemFor(channel, 2, 3);
        $.expectSemanticsIdSelected(page, selected: true);
        $.expectSemanticsIdSelected(item, selected: true);
      }
      _expectStrength($, SemanticsIds.controllerSwingStrength, '关');
      _expectStrength($, SemanticsIds.controllerVibrationStrength, '关');
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'bluetooth.focus.03: resonance vibration selection takes over and turns swing off',
    ($) async {
      final session = await _startConnectedSession(
        $,
        caseId: 'bluetooth.focus.03',
      );
      final fixture = await _seedThreePages(session.container);
      final vibrationTarget = fixture.vibration[9];

      await _openController($);
      await _selectControllerWaveformAndStrength(
        $,
        session.container,
        channel: 'swing',
        page: 1,
        index: 2,
        strengthIdentifier: SemanticsIds.controllerSwingStrength,
        strength: 3,
      );
      await _selectControllerWaveformAndStrength(
        $,
        session.container,
        channel: 'vibration',
        page: 1,
        index: 2,
        strengthIdentifier: SemanticsIds.controllerVibrationStrength,
        strength: 3,
      );
      await _returnToHomeFromController($, session.container);
      await _openPlayablePlayer($, session.container);
      await _expandDevicePanel($);
      await _choosePresetInPanel(
        $,
        channel: 'vibration',
        waveformId: vibrationTarget.id,
      );
      await _setPanelStrength(
        $,
        SemanticsIds.resonancePlayerPresetStrengthFor('vibration'),
        index: 1,
        expectedValue: '弱',
      );

      await _returnToControllerFromPlayer($);
      _expectControllerSelection($, channel: 'vibration', page: 2, index: 1);
      _expectStrength($, SemanticsIds.controllerVibrationStrength, '弱');
      _expectStrength($, SemanticsIds.controllerSwingStrength, '关');
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'bluetooth.focus.04: resonance swing selection takes over and turns vibration off',
    ($) async {
      final session = await _startConnectedSession(
        $,
        caseId: 'bluetooth.focus.04',
      );
      final fixture = await _seedThreePages(session.container);
      final swingTarget = fixture.swing[11];

      await _openController($);
      await _selectControllerWaveformAndStrength(
        $,
        session.container,
        channel: 'vibration',
        page: 0,
        index: 1,
        strengthIdentifier: SemanticsIds.controllerVibrationStrength,
        strength: 3,
      );
      await _returnToHomeFromController($, session.container);
      await _openPlayablePlayer($, session.container);
      await _expandDevicePanel($);
      await _choosePresetInPanel(
        $,
        channel: 'swing',
        waveformId: swingTarget.id,
      );
      await _setPanelStrength(
        $,
        SemanticsIds.resonancePlayerPresetStrengthFor('swing'),
        index: 1,
        expectedValue: '弱',
      );

      await _returnToControllerFromPlayer($);
      _expectControllerSelection($, channel: 'swing', page: 2, index: 3);
      _expectStrength($, SemanticsIds.controllerSwingStrength, '弱');
      _expectStrength($, SemanticsIds.controllerVibrationStrength, '关');
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'bluetooth.focus.05: controller swing preset replaces both resonance strengths',
    ($) async {
      final session = await _startConnectedSession(
        $,
        caseId: 'bluetooth.focus.05',
      );
      final fixture = await _seedThreePages(session.container);
      final swingTarget = fixture.swing[0];

      await _openPlayablePlayer($, session.container);
      await _expandDevicePanel($);
      await $.tapById(SemanticsIds.resonancePlayerModeResonance);
      await _waitForSignalMode(session.container, SignalMode.resonance, $);
      await _setPanelStrength(
        $,
        SemanticsIds.resonancePlayerResonanceStrengthFor('swing'),
        index: 1,
        expectedValue: '弱',
      );
      await _setPanelStrength(
        $,
        SemanticsIds.resonancePlayerResonanceStrengthFor('vibration'),
        index: 1,
        expectedValue: '弱',
      );

      await _returnToControllerFromPlayer($);
      await _selectControllerWaveformAndStrength(
        $,
        session.container,
        channel: 'swing',
        page: 0,
        index: 0,
        strengthIdentifier: SemanticsIds.controllerSwingStrength,
        strength: 2,
      );
      await _returnToHomeFromController($, session.container);
      await _openExistingPlayer($);
      await _expandDevicePanel($);

      expect(
        $.semanticsIdLabel(
          SemanticsIds.resonancePlayerPresetSelectedWaveformFor('swing'),
        ),
        swingTarget.name,
      );
      _expectStrength(
        $,
        SemanticsIds.resonancePlayerPresetStrengthFor('swing'),
        '中',
      );
      _expectStrength(
        $,
        SemanticsIds.resonancePlayerPresetStrengthFor('vibration'),
        '关',
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'bluetooth.focus.06: controller vibration preset replaces both resonance strengths',
    ($) async {
      final session = await _startConnectedSession(
        $,
        caseId: 'bluetooth.focus.06',
      );
      final fixture = await _seedThreePages(session.container);
      final vibrationTarget = fixture.vibration[0];

      await _openPlayablePlayer($, session.container);
      await _expandDevicePanel($);
      await $.tapById(SemanticsIds.resonancePlayerModeResonance);
      await _waitForSignalMode(session.container, SignalMode.resonance, $);
      await _setPanelStrength(
        $,
        SemanticsIds.resonancePlayerResonanceStrengthFor('swing'),
        index: 1,
        expectedValue: '弱',
      );
      await _returnToControllerFromPlayer($);
      await _selectControllerWaveformAndStrength(
        $,
        session.container,
        channel: 'vibration',
        page: 0,
        index: 0,
        strengthIdentifier: SemanticsIds.controllerVibrationStrength,
        strength: 2,
      );
      await _returnToHomeFromController($, session.container);
      await _openExistingPlayer($);
      await _expandDevicePanel($);

      expect(
        $.semanticsIdLabel(
          SemanticsIds.resonancePlayerPresetSelectedWaveformFor('vibration'),
        ),
        vibrationTarget.name,
      );
      _expectStrength(
        $,
        SemanticsIds.resonancePlayerPresetStrengthFor('vibration'),
        '中',
      );
      _expectStrength(
        $,
        SemanticsIds.resonancePlayerPresetStrengthFor('swing'),
        '关',
      );
    },
    skip: skipUnlessHome,
  );
}

Future<PatrolTestContext> _startConnectedSession(
  PatrolIntegrationTester $, {
  required String caseId,
}) async {
  final controller = PatrolOverrides.controllerOffline(connected: true);
  final session = await PatrolTestContext.startHome(
    $,
    caseId: caseId,
    overrides: controller.overrides,
  );
  session.addCleanup(() async {
    await session.container
        .read(playerStateNotifierProvider.notifier)
        .clearPlaylist();
    await ResonanceSeed.clear(session.container);
  });
  session.addCleanup(() => ControllerSeed.clearBinding(session.container));
  final repository = session.container.read(controllerRepositoryProvider);
  final originalSlots = await repository.getAllFavoriteSlots();
  session.addCleanup(() async {
    for (final channel in WaveformChannel.values) {
      await repository.replaceFavoriteSlotsForChannel(
        channel,
        originalSlots.where((slot) => slot.channel == channel).toList(),
      );
    }
  });
  await ControllerSeed.seedBinding(session.container);
  return session;
}

Future<({Waveform swing, Waveform vibration})> _seedOnlySecondPageSecondSlot(
  ProviderContainer container,
) async {
  final repository = container.read(controllerRepositoryProvider);
  await repository.initializeOfficialCatalog();

  Future<Waveform> seedChannel(WaveformChannel channel) async {
    final waveform = Waveform(
      id: 0,
      name: 'Patrol${channel == WaveformChannel.swing ? '摇摆' : '震动'}第2页第2槽',
      channel: channel,
      kind: WaveformKind.custom,
      isBuiltIn: false,
      keyframes: const [WaveformKeyframe(timeMs: 0, value: 60)],
    );
    final id = await repository.saveWaveform(waveform);
    final saved = waveform.copyWith(id: id);
    await repository.replaceFavoriteSlotsForChannel(channel, [
      FavoriteSlot(channel: channel, page: 1, index: 1, waveformId: id),
    ]);
    return saved;
  }

  final swing = await seedChannel(WaveformChannel.swing);
  final vibration = await seedChannel(WaveformChannel.vibration);
  container.invalidate(waveformsProvider);
  container.invalidate(favoriteSlotsProvider);
  return (swing: swing, vibration: vibration);
}

Future<({List<Waveform> swing, List<Waveform> vibration})> _seedThreePages(
  ProviderContainer container,
) async {
  final repository = container.read(controllerRepositoryProvider);
  await repository.initializeOfficialCatalog();
  final allWaveforms = await repository.getAllWaveforms();

  final waveformsByChannel = <WaveformChannel, List<Waveform>>{};
  for (final channel in WaveformChannel.values) {
    final waveforms = allWaveforms
        .where(
          (waveform) =>
              waveform.channel == channel &&
              waveform.effectiveKind == WaveformKind.official,
        )
        .take(12)
        .toList(growable: false);
    expect(waveforms, hasLength(12));
    waveformsByChannel[channel] = waveforms;
    await repository.replaceFavoriteSlotsForChannel(channel, [
      for (var offset = 0; offset < waveforms.length; offset++)
        FavoriteSlot(
          channel: channel,
          page: offset ~/ 4,
          index: offset % 4,
          waveformId: waveforms[offset].id,
        ),
    ]);
  }
  container.invalidate(waveformsProvider);
  container.invalidate(favoriteSlotsProvider);
  return (
    swing: waveformsByChannel[WaveformChannel.swing]!,
    vibration: waveformsByChannel[WaveformChannel.vibration]!,
  );
}

Future<void> _openController(PatrolIntegrationTester $) async {
  await $.tapById(SemanticsIds.homeMenuController);
  await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
  await $.waitForSemanticsIdEnabled(SemanticsIds.controllerSwingStrength);
}

Future<void> _assertOnlySecondSlotInControllerEditor(
  PatrolIntegrationTester $,
  ProviderContainer container, {
  required WaveformChannel channel,
  required String expectedName,
}) async {
  final settings =
      channel == WaveformChannel.swing
          ? SemanticsIds.controllerSwingWaveformSettings
          : SemanticsIds.controllerVibrationWaveformSettings;
  await ControllerWaveformActions.scrollControllerUntilVisible(
    $,
    container,
    settings,
  );
  await $.tapById(settings);
  if (channel == WaveformChannel.vibration) {
    await $.tapById('controller.waveform.channel.vibration');
  }
  await $.tapById(SemanticsIds.controllerWaveformCommonPageFor(1));
  for (var index = 0; index < 4; index++) {
    final item = SemanticsIds.controllerWaveformCommonItemFor(1, index);
    if (index == 1) {
      expect($.semanticsIdLabel(item), '常用波形$expectedName');
      $.expectSemanticsIdSelected(item, selected: true);
    } else {
      expect($.semanticsIdLabel(item), '空波形位');
      $.expectSemanticsIdSelected(item, selected: false);
    }
  }
  await $.tapById('controller.waveform.edit.cancel');
  await $.waitForSemanticsId(SemanticsIds.controllerConnectionStatus);
}

Future<void> _returnToHomeFromController(
  PatrolIntegrationTester $,
  ProviderContainer container,
) async {
  await ControllerWaveformActions.scrollControllerUntilVisible(
    $,
    container,
    SemanticsIds.controllerScreenBack,
  );
  await $.tapById(SemanticsIds.controllerScreenBack);
  await $.waitForSemanticsId(SemanticsIds.homeMenuResonance);
}

Future<void> _openPlayablePlayer(
  PatrolIntegrationTester $,
  ProviderContainer container,
) async {
  final directory = await MediaFixtures.createDir();
  final importDirectory =
      container.read(fileManagerProvider).getImportDirectory();
  await Directory(importDirectory).create(recursive: true);
  final name = 'bluetooth_focus_${DateTime.now().microsecondsSinceEpoch}';
  final temporaryPath = await MediaFixtures.writeWav(
    directory,
    name: name,
    duration: const Duration(minutes: 2),
  );
  final stored = File('$importDirectory/$name.wav');
  await File(temporaryPath).copy(stored.path);
  final uid =
      (await PlaylistSeed.seed(
        container,
        count: 1,
        filePaths: [stored.path],
      )).single;

  final notifier = container.read(playerStateNotifierProvider.notifier);
  await container.read(audioPlayerServiceProvider).initialize();
  await notifier.playPlaylistItem(uid);
  await ResonanceActions.waitForPlayer(
    $,
    container,
    entryUid: uid,
    isPlaying: true,
    reason: '测试前置：用于进入设备控制面板的音频未开始播放',
  );

  await $.tapById(SemanticsIds.homeMenuResonance);
  await $.waitForSemanticsId(SemanticsIds.resonanceMiniPlayerOpen);
  await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
  await $.waitForSemanticsId(SemanticsIds.resonancePlayerDevicePanelToggle);
}

Future<void> _openExistingPlayer(PatrolIntegrationTester $) async {
  await $.tapById(SemanticsIds.homeMenuResonance);
  await $.waitForSemanticsId(SemanticsIds.resonanceMiniPlayerOpen);
  await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
  await $.waitForSemanticsId(SemanticsIds.resonancePlayerDevicePanelToggle);
}

Future<void> _returnToControllerFromPlayer(PatrolIntegrationTester $) async {
  await $.tapById(SemanticsIds.commonBack);
  await $.waitForSemanticsId(SemanticsIds.homeMenuController);
  await $.tapById(SemanticsIds.homeMenuController);
  await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
}

Future<void> _selectControllerWaveformAndStrength(
  PatrolIntegrationTester $,
  ProviderContainer container, {
  required String channel,
  required int page,
  required int index,
  required String strengthIdentifier,
  required int strength,
}) async {
  await ControllerWaveformActions.selectControllerWaveform(
    $,
    container,
    channel: channel,
    page: page,
    index: index,
  );
  await ControllerWaveformActions.selectStrength(
    $,
    container,
    strengthIdentifier,
    index: strength,
  );
}

Future<void> _choosePresetInPanel(
  PatrolIntegrationTester $, {
  required String channel,
  required int waveformId,
}) async {
  await $.tapById(SemanticsIds.resonancePlayerPresetSwitchFor(channel));
  final row = SemanticsIds.resonancePlayerPresetRowFor(channel, waveformId);
  await $.tapById(row);
  await $.tapById(SemanticsIds.resonancePlayerPresetDone);
  await $.waitUntilSemanticsIdAbsent(SemanticsIds.resonancePlayerPresetDone);
}

Future<void> _setPanelStrength(
  PatrolIntegrationTester $,
  String identifier, {
  required int index,
  required String expectedValue,
}) async {
  await $.waitForSemanticsId(identifier);
  final rect = $.tester.getRect($.semanticsId(identifier));
  final dx = index == 3 ? rect.right - 4 : rect.left + rect.width * (index / 3);
  await $.tester.tapAt(Offset(dx, rect.top + rect.height / 2));
  await $.tester.pump(const Duration(milliseconds: 300));
  _expectStrength($, identifier, expectedValue);
}

void _expectControllerSelection(
  PatrolIntegrationTester $, {
  required String channel,
  required int page,
  required int index,
}) {
  $.expectSemanticsIdSelected(
    SemanticsIds.controllerWaveformPageFor(channel, page),
    selected: true,
  );
  $.expectSemanticsIdSelected(
    SemanticsIds.controllerWaveformItemFor(channel, page, index),
    selected: true,
  );
}

Future<void> _expandDevicePanel(PatrolIntegrationTester $) async {
  await $.tapById(SemanticsIds.resonancePlayerDevicePanelToggle);
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    if ($.semanticsIdLabel(SemanticsIds.resonancePlayerDevicePanelToggle) ==
        '收起设备控制') {
      return;
    }
    await $.tester.pump(const Duration(milliseconds: 100));
  }
  throw TestFailure('设备控制面板未在 10 秒内展开');
}

Future<void> _waitForSignalMode(
  ProviderContainer container,
  SignalMode expected,
  PatrolIntegrationTester $,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    if (container.read(signalModeNotifierProvider) == expected) return;
    await $.tester.pump(const Duration(milliseconds: 100));
  }
  throw TestFailure('信号模式未切换为 ${expected.name}');
}

void _expectStrength(
  PatrolIntegrationTester $,
  String identifier,
  String expected,
) {
  expect(
    $.tester.getSemantics($.semanticsId(identifier)),
    isSemantics(value: expected),
    reason: '$identifier 应为$expected',
  );
}
