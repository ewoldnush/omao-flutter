import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/file_manager.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/data/fakes/patrol_ble_connection_manager.dart';
import '../support/data/seeds/controller_seed.dart';
import '../support/data/seeds/resonance_seed.dart';
import '../support/media_fixtures.dart';
import '../support/patrol_extensions.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/semantics_ids.dart';
import '../support/ui/resonance_actions.dart';

/// 音频暂停对同步共鸣与预设蓝牙输出的影响。
void main() {
  final skip = !PatrolDartDefines.launchesHome;

  patrolTest(
    'bluetooth.basic.02: pausing audio pauses resonance output but keeps weak strengths',
    ($) async {
      final session = await _startConnectedSession($, 'bluetooth.basic.02');
      final prepared = await _preparePlayableEntryWithSignal(session.context);

      await _waitForEntryPlaying($, session.context.container, prepared.uid);
      await _openExpandedDevicePanel($);
      await $.tapById(SemanticsIds.resonancePlayerModeResonance);
      await _waitForMode(session.context.container, SignalMode.resonance, $);
      await _setStrength(
        $,
        SemanticsIds.resonancePlayerResonanceStrengthFor('swing'),
      );
      await _setStrength(
        $,
        SemanticsIds.resonancePlayerResonanceStrengthFor('vibration'),
      );
      await _waitForNonZeroOutput(session.ble, $);

      await $.tapById(SemanticsIds.resonancePlayerPlayPause);
      await ResonanceActions.waitForEntryPlayback(
        $,
        session.context,
        entryId: prepared.entryId,
        isPlaying: false,
        reason: '暂停后音频应停止播放',
      );
      await _waitForIdleAndNoFurtherOutput(session.ble, $);
      _expectStrength(
        $,
        SemanticsIds.resonancePlayerResonanceStrengthFor('swing'),
        '弱',
      );
      _expectStrength(
        $,
        SemanticsIds.resonancePlayerResonanceStrengthFor('vibration'),
        '弱',
      );

      session.ble.writes.clear();
      await $.tapById(SemanticsIds.resonancePlayerPlayPause);
      await ResonanceActions.waitForEntryPlayback(
        $,
        session.context,
        entryId: prepared.entryId,
        isPlaying: true,
        reason: '恢复后音频应继续播放',
      );
      await _waitForNonZeroOutput(session.ble, $);
    },
    skip: skip,
  );

  patrolTest('bluetooth.basic.03: pausing audio keeps preset output running', (
    $,
  ) async {
    final session = await _startConnectedSession($, 'bluetooth.basic.03');
    final prepared = await _preparePlayableEntryWithSignal(session.context);
    final presets = await _seedPresetCandidates(session.context.container);

    await _waitForEntryPlaying($, session.context.container, prepared.uid);
    await _openExpandedDevicePanel($);
    await $.tapById(SemanticsIds.resonancePlayerModePreset);
    await $.waitForSemanticsId(SemanticsIds.resonancePlayerPresetDone);
    await $.waitForSemanticsId(
      SemanticsIds.resonancePlayerPresetRowFor('swing', presets.swing.id),
    );
    await $.waitForSemanticsId(
      SemanticsIds.resonancePlayerPresetRowFor(
        'vibration',
        presets.vibration.id,
      ),
    );
    await $.tapById(
      SemanticsIds.resonancePlayerPresetRowFor('swing', presets.swing.id),
    );
    await $.tapById(
      SemanticsIds.resonancePlayerPresetRowFor(
        'vibration',
        presets.vibration.id,
      ),
    );
    await $.tapById(SemanticsIds.resonancePlayerPresetDone);
    await $.waitUntilSemanticsIdAbsent(SemanticsIds.resonancePlayerPresetDone);
    await _setStrength(
      $,
      SemanticsIds.resonancePlayerPresetStrengthFor('swing'),
    );
    await _setStrength(
      $,
      SemanticsIds.resonancePlayerPresetStrengthFor('vibration'),
    );
    await _waitForNonZeroOutput(session.ble, $);

    session.ble.writes.clear();
    await $.tapById(SemanticsIds.resonancePlayerPlayPause);
    await ResonanceActions.waitForEntryPlayback(
      $,
      session.context,
      entryId: prepared.entryId,
      isPlaying: false,
      reason: '暂停后音频应停止播放',
    );
    await _waitForNonZeroOutput(session.ble, $);
  }, skip: skip);
}

Future<({PatrolTestContext context, PatrolBleConnectionManager ble})>
_startConnectedSession(PatrolIntegrationTester $, String caseId) async {
  final device = PatrolOverrides.controllerOffline(connected: true);
  final context = await PatrolTestContext.startHome(
    $,
    caseId: caseId,
    overrides: device.overrides,
  );
  context.addCleanup(() async {
    await context.container
        .read(playerStateNotifierProvider.notifier)
        .clearPlaylist();
    await ResonanceSeed.clear(context.container);
  });
  context.addCleanup(() => ControllerSeed.clearBinding(context.container));
  final controllerRepository = context.container.read(
    controllerRepositoryProvider,
  );
  final originalSlots = await controllerRepository.getAllFavoriteSlots();
  context.addCleanup(() async {
    for (final channel in WaveformChannel.values) {
      await controllerRepository.replaceFavoriteSlotsForChannel(
        channel,
        originalSlots.where((slot) => slot.channel == channel).toList(),
      );
    }
  });
  await ControllerSeed.seedBinding(context.container);
  return (context: context, ble: device.ble);
}

Future<({int entryId, String uid})> _preparePlayableEntryWithSignal(
  PatrolTestContext context,
) async {
  final container = context.container;
  final temporaryDirectory = await MediaFixtures.createDir();
  final importDirectory =
      container.read(fileManagerProvider).getImportDirectory();
  await Directory(importDirectory).create(recursive: true);
  final name =
      'patrol_bluetooth_pause_${DateTime.now().microsecondsSinceEpoch}';
  final temporaryAudio = await MediaFixtures.writeWav(
    temporaryDirectory,
    name: name,
    duration: const Duration(minutes: 2),
  );
  final audioFile = File('$importDirectory/$name.wav');
  await File(temporaryAudio).copy(audioFile.path);
  final uid =
      (await PlaylistSeed.seed(
        container,
        count: 1,
        filePaths: [audioFile.path],
      )).single;
  final entryId =
      (await container.read(resonanceRepositoryProvider).getAllEntries())
          .single
          .id;
  final signalFile = File(
    '${container.read(fileManagerProvider).getImportDirectory()}/'
    'patrol_pause_signal_$entryId.json',
  );
  await signalFile.writeAsString(
    jsonEncode({
      'keyframes': [
        {'timestampMs': 0, 'swing': 100, 'vibration': 100},
        {'timestampMs': 60000, 'swing': 100, 'vibration': 100},
      ],
    }),
  );
  await container
      .read(resonanceRepositoryProvider)
      .insertSignalFile(entryId, signalFile.path);
  context.addCleanup(() async {
    if (await signalFile.exists()) {
      await signalFile.delete();
    }
  });
  await container.read(audioPlayerServiceProvider).initialize();
  await container
      .read(playerStateNotifierProvider.notifier)
      .playPlaylistItem(uid);
  return (entryId: entryId, uid: uid);
}

Future<void> _waitForEntryPlaying(
  PatrolIntegrationTester $,
  ProviderContainer container,
  String uid,
) => ResonanceActions.waitForPlayer(
  $,
  container,
  entryUid: uid,
  isPlaying: true,
  reason: '测试前置：音频应已开始播放',
);

Future<({Waveform swing, Waveform vibration})> _seedPresetCandidates(
  ProviderContainer container,
) async {
  final repository = container.read(controllerRepositoryProvider);
  await repository.initializeOfficialCatalog();
  final all = await repository.getAllWaveforms();

  Future<Waveform> seed(WaveformChannel channel) async {
    final waveform = all.firstWhere(
      (item) =>
          item.channel == channel &&
          item.effectiveKind == WaveformKind.official,
    );
    await repository.replaceFavoriteSlotsForChannel(channel, [
      FavoriteSlot(
        channel: channel,
        page: 0,
        index: 0,
        waveformId: waveform.id,
      ),
    ]);
    return waveform;
  }

  final swing = await seed(WaveformChannel.swing);
  final vibration = await seed(WaveformChannel.vibration);
  container.invalidate(waveformsProvider);
  container.invalidate(favoriteSlotsProvider);
  return (swing: swing, vibration: vibration);
}

Future<void> _openExpandedDevicePanel(PatrolIntegrationTester $) async {
  await $.tapById(SemanticsIds.homeMenuResonance);
  await $.waitForSemanticsId(SemanticsIds.resonanceMiniPlayerOpen);
  await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
  await $.waitForSemanticsId(SemanticsIds.resonancePlayerDevicePanelToggle);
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

Future<void> _waitForMode(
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

Future<void> _setStrength(PatrolIntegrationTester $, String identifier) async {
  await $.waitForSemanticsId(identifier);
  final rect = $.tester.getRect($.semanticsId(identifier));
  await $.tester.tapAt(Offset(rect.left + rect.width / 3, rect.center.dy));
  await $.tester.pump(const Duration(milliseconds: 300));
  _expectStrength($, identifier, '弱');
}

Future<void> _waitForNonZeroOutput(
  PatrolBleConnectionManager ble,
  PatrolIntegrationTester $,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    if (ble.writes.any(_isTwoChannelNonZero)) return;
    await $.tester.pump(const Duration(milliseconds: 100));
  }
  throw TestFailure('10 秒内未收到同时包含摇摆和震动的非零 BLE 信号');
}

Future<void> _waitForIdleAndNoFurtherOutput(
  PatrolBleConnectionManager ble,
  PatrolIntegrationTester $,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    if (ble.writes.any(_isIdle)) {
      final writesAfterIdle = ble.writes.length;
      await $.tester.pump(const Duration(milliseconds: 500));
      expect(
        ble.writes.skip(writesAfterIdle).any(_isTwoChannelNonZero),
        isFalse,
        reason: '同步共鸣暂停后不得继续发送非零双通道信号',
      );
      return;
    }
    await $.tester.pump(const Duration(milliseconds: 100));
  }
  throw TestFailure('暂停后 10 秒内未收到 BLE 归零信号');
}

bool _isTwoChannelNonZero(Uint8List payload) =>
    payload.length >= 2 && payload[0] > 0 && payload[1] > 0;

bool _isIdle(Uint8List payload) =>
    payload.length >= 2 && payload[0] == 0 && payload[1] == 0;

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
