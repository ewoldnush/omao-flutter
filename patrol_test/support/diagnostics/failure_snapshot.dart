import 'dart:io';

import 'package:flutter/rendering.dart' show RenderBox;
import 'package:flutter/widgets.dart' show Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:patrol/patrol.dart';

import '../app_launcher.dart';
import '../fixture_store.dart';
import '../runtime/patrol_test_context.dart';

/// Patrol 失败报告的统一状态片段。
///
/// 快照只读取内存状态与已导入素材的文件元信息，不产生网络请求或额外业务动作。
abstract final class FailureSnapshot {
  /// 领域无关的 Patrol 上下文快照。
  ///
  /// 复杂 flow 在等待或断言失败时应使用它；领域 action 可在 [details] 中补充
  /// 仓库读回值、当前选择项等状态，不需要各自重新拼 case/route/语义节点信息。
  static String context(
    PatrolTestContext context,
    PatrolIntegrationTester $, {
    Iterable<ResolvedFixture> fixtures = const [],
    Iterable<String> semanticsIds = const [],
    Map<String, Object?> details = const {},
  }) {
    final fixtureInfo = fixtures
        .map(
          (fixture) =>
              '${fixture.slot.name}{profile=${fixture.profileId},'
              'path=${fixture.sourcePath},sha256=${fixture.sha256}}',
        )
        .join(', ');
    final detailsInfo = details.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join(', ');
    return '[PatrolFailureSnapshot]\n'
        'caseId=${context.caseId} route=${PatrolDartDefines.normalizedRoute}\n'
        'fixtures=[$fixtureInfo]\n'
        'topText=[${topVisibleTexts().join('；')}]\n'
        'semantics=[${_semanticsStates($, semanticsIds)}]\n'
        'details=[$detailsInfo]';
  }

  static String fixturePlayback(
    PatrolTestContext context,
    PatrolIntegrationTester $, {
    Iterable<ResolvedFixture> fixtures = const [],
    Iterable<String> semanticsIds = const [],
  }) {
    final container = context.container;
    final state = container.read(playerStateNotifierProvider);
    final entry = state.currentEntry;
    final player = container.read(audioPlayerServiceProvider).player;
    final path = entry?.filePath;
    return '${FailureSnapshot.context(context, $, fixtures: fixtures, semanticsIds: semanticsIds, details: {'entryId': entry?.id, 'path': path, 'file': _fileInfo(path)})}\n[FixturePlaybackDiagnostic]\n'
        'entryId=${entry?.id} path=$path ${_fileInfo(path)}\n'
        'statePlaying=${state.isPlaying} statePosition=${state.position} '
        'stateDuration=${state.duration}\n'
        'playerPlaying=${player.playing} playerPosition=${player.position} '
        'playerDuration=${player.duration} '
        'processingState=${player.processingState.name}';
  }

  /// 页面顶部可见的文本。操作层可记录基线，再从差集识别本次点击的错误提示。
  static Set<String> topVisibleTexts() =>
      find
          .byType(Text)
          .evaluate()
          .where((element) {
            final renderObject = element.renderObject;
            return renderObject is RenderBox &&
                renderObject.attached &&
                renderObject.localToGlobal(Offset.zero).dy >= 0 &&
                renderObject.localToGlobal(Offset.zero).dy < 300;
          })
          .map((element) {
            final text = element.widget as Text;
            return text.data ?? text.textSpan?.toPlainText() ?? '';
          })
          .where((text) => text.trim().isNotEmpty)
          .toSet();

  static String _fileInfo(String? path) {
    if (path == null || path.isEmpty) return 'exists=null bytes=null';
    try {
      final file = File(path);
      final exists = file.existsSync();
      return 'exists=$exists bytes=${exists ? file.lengthSync() : null}';
    } on FileSystemException catch (error) {
      return 'fileInfoError=$error';
    }
  }

  static String _semanticsStates(
    PatrolIntegrationTester $,
    Iterable<String> ids,
  ) => ids
      .toSet()
      .map((id) {
        final finder = find.bySemanticsIdentifier(id);
        final count = finder.evaluate().length;
        if (count != 1) return '$id={matches=$count}';
        try {
          final node = $.tester.getSemantics(finder);
          return '$id={enabled=${node.flagsCollection.isEnabled}}';
        } catch (error) {
          return '$id={semanticsError=$error}';
        }
      })
      .join(', ');
}
