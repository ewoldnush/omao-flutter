import 'dart:ui' show Tristate;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:patrol/patrol.dart';

import '../diagnostics/failure_snapshot.dart';
import '../fixture_store.dart';
import '../patrol_extensions.dart';
import '../runtime/patrol_test_context.dart';
import '../semantics_ids.dart';

/// 共振真实媒体流程的稳定 UI 操作与失败诊断。
abstract final class ResonanceActions {
  static Future<void> openEntryAndWaitPlaying(
    PatrolIntegrationTester $,
    PatrolTestContext context, {
    required int entryId,
    Iterable<ResolvedFixture> fixtures = const [],
  }) async {
    final container = context.container;
    await $.tapById(SemanticsIds.homeMenuResonance);
    final entry = SemanticsIds.resonanceAudioItemFor(entryId);
    await $.waitForSemanticsId(entry);
    final before = FailureSnapshot.topVisibleTexts();
    await $.tapById(entry);
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(deadline)) {
      final state = container.read(playerStateNotifierProvider);
      if (state.currentEntry?.id == entryId && state.isPlaying) return;
      final feedback = FailureSnapshot.topVisibleTexts().difference(before);
      if (feedback.isNotEmpty &&
          state.currentEntry?.id == entryId &&
          !state.isPlaying) {
        throw TestFailure(
          '点击真实音频条目后应开始播放。页面播放失败提示：${feedback.join('；')}。'
          '${_snapshot(context, $, fixtures, [entry, SemanticsIds.resonanceMiniPlayerPlayPause])}',
        );
      }
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    throw TestFailure(
      '点击真实音频条目后应开始播放。'
      '${_snapshot(context, $, fixtures, [entry, SemanticsIds.resonanceMiniPlayerPlayPause])}',
    );
  }

  static Future<void> waitForSeekEnabled(
    PatrolIntegrationTester $,
    PatrolTestContext context, {
    Iterable<ResolvedFixture> fixtures = const [],
  }) async {
    const id = SemanticsIds.resonancePlayerSeek;
    await $.waitForSemanticsId(id, timeout: const Duration(seconds: 10));
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    final finder = $.semanticsId(id);
    while (DateTime.now().isBefore(deadline)) {
      if ($.tester.getSemantics(finder).flagsCollection.isEnabled ==
          Tristate.isTrue) {
        return;
      }
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    throw TestFailure(
      '$id 在 10s 内没有变为可用。${_snapshot(context, $, fixtures, [id])}',
    );
  }

  /// 等待 mini player 的播放列表入口完成可点击状态。
  static Future<void> waitForMiniPlayerReady(
    PatrolIntegrationTester $,
    ProviderContainer container,
  ) async {
    final context = PatrolTestContext.requireFor(container);
    const id = SemanticsIds.resonanceMiniPlayerPlaylist;
    await $.waitForSemanticsId(id);
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    final finder = $.semanticsId(id);
    while (DateTime.now().isBefore(deadline)) {
      if ($.tester.getSemantics(finder).flagsCollection.isEnabled ==
          Tristate.isTrue) {
        return;
      }
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    throw TestFailure(
      '$id 在 10s 内没有变为可用。${_snapshot(context, $, const [], [id])}',
    );
  }

  /// 等待非 fixture 播放列表的条目与播放器状态同时收敛。
  static Future<void> waitForPlayer(
    PatrolIntegrationTester $,
    ProviderContainer container, {
    String? entryUid,
    bool? isPlaying,
    required String reason,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final context = PatrolTestContext.requireFor(container);
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final playlist = container.read(playlistServiceProvider).currentPlaylist;
      final player = container.read(playerStateNotifierProvider);
      final entryMatches =
          entryUid == null || playlist.currentItem?.uid == entryUid;
      final playingMatches = isPlaying == null || player.isPlaying == isPlaying;
      if (entryMatches && playingMatches) return;
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    final playlist = container.read(playlistServiceProvider).currentPlaylist;
    final player = container.read(playerStateNotifierProvider);
    final trace = container
        .read(playerStateNotifierProvider.notifier)
        .playbackAdvanceTrace
        .join(' | ');
    throw TestFailure(
      '$reason（实际 uid=${playlist.currentItem?.uid}，isPlaying=${player.isPlaying}）。'
      '${FailureSnapshot.context(context, $, semanticsIds: [SemanticsIds.resonanceMiniPlayerPlayPause], details: {'expectedUid': entryUid, 'expectedPlaying': isPlaying, 'actualUid': playlist.currentItem?.uid, 'actualPlaying': player.isPlaying, 'playbackAdvanceTrace': trace})}',
    );
  }

  static Future<void> waitForEntryPlayback(
    PatrolIntegrationTester $,
    PatrolTestContext context, {
    required int entryId,
    required bool isPlaying,
    required String reason,
    Iterable<ResolvedFixture> fixtures = const [],
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final state = context.container.read(playerStateNotifierProvider);
      if (state.currentEntry?.id == entryId && state.isPlaying == isPlaying) {
        return;
      }
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    throw TestFailure(
      '$reason。${_snapshot(context, $, fixtures, [SemanticsIds.resonanceMiniPlayerPlayPause])}',
    );
  }

  static Future<void> waitForPositionAtLeast(
    PatrolIntegrationTester $,
    PatrolTestContext context,
    Duration target, {
    required String reason,
    Iterable<ResolvedFixture> fixtures = const [],
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (context.container.read(playerStateNotifierProvider).position >=
          target) {
        return;
      }
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    throw TestFailure(
      '$reason（实际位置=${context.container.read(playerStateNotifierProvider).position}，目标=$target）。'
      '${_snapshot(context, $, fixtures, [SemanticsIds.resonancePlayerSeek])}',
    );
  }

  static Future<void> waitForText(
    PatrolIntegrationTester $,
    PatrolTestContext context,
    String text, {
    required String reason,
    Iterable<ResolvedFixture> fixtures = const [],
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (find.text(text).evaluate().isNotEmpty) return;
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    throw TestFailure('$reason。${_snapshot(context, $, fixtures, const [])}');
  }

  /// seek 后验证字幕 cue：同时约束播放器位置和文本，避免仅因页面缓存中的旧文本
  /// 出现而误判成功。
  static Future<void> seekAndAssertSubtitleCue(
    PatrolIntegrationTester $,
    PatrolTestContext context, {
    required Duration target,
    required String text,
    Iterable<ResolvedFixture> fixtures = const [],
    Duration tolerance = const Duration(milliseconds: 700),
    Duration timeout = const Duration(seconds: 10),
  }) async {
    await context.container
        .read(playerStateNotifierProvider.notifier)
        .seekTo(target);
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final position =
          context.container.read(playerStateNotifierProvider).position;
      final inRange = (position - target).abs() <= tolerance;
      if (inRange && find.text(text).evaluate().isNotEmpty) return;
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    final actual = context.container.read(playerStateNotifierProvider).position;
    throw TestFailure(
      '字幕 cue 未在允许时间窗内显示（目标=${target.inMilliseconds}ms，'
      '容差=±${tolerance.inMilliseconds}ms，实际=${actual.inMilliseconds}ms，'
      '期望文本="$text"）。${_snapshot(context, $, fixtures, const [])}',
    );
  }

  static String _snapshot(
    PatrolTestContext context,
    PatrolIntegrationTester $,
    Iterable<ResolvedFixture> fixtures,
    Iterable<String> semanticsIds,
  ) => FailureSnapshot.fixturePlayback(
    context,
    $,
    fixtures: fixtures,
    semanticsIds: semanticsIds,
  );
}
