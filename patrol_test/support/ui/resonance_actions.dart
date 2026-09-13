import 'dart:ui' show Tristate;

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
