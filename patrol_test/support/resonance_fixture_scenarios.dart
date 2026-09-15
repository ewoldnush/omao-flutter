import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';

import '../../test_support/fixtures/fixture_protocol.dart';
import 'data/seeds/resonance_seed.dart';
import 'fixtures/fixture_imports.dart';
import 'fixture_store.dart';

/// 为真实媒体 Patrol 用例准备用户导入目录和本地数据库记录。
///
/// 文件始终先经 [FixtureStore] 下载并校验，再复制进当前测试用户的 imports/；
/// 这使播放器读到的路径与真实导入后的持久化路径一致。
abstract final class ResonanceFixtureScenarios {
  static Future<PreparedResonanceFixture> preparePlayback(
    ProviderContainer container,
    PatrolFixtureScenario scenario,
  ) async {
    final fixtures = await FixtureStore.requireScenario(scenario);
    final plan = ResonanceFixturePlan.forScenario(scenario);
    final audio = fixtures[plan.audioSlot];
    final audioPath = await FixtureImports.copyIntoCurrentUserImports(
      container,
      audio,
      stem: '${scenario.name}_audio',
    );
    final entryId =
        (await ResonanceSeed.seedEntries(
          container,
          count: 1,
          titles: ['Patrol ${scenario.name}'],
          filePaths: [audioPath],
        )).single;

    String? subtitlePath;
    List<String> subtitleLines = const [];
    List<SubtitleCueExpectation> subtitleCues = const [];
    if (plan.subtitleSlot case final subtitleSlot?) {
      final subtitle = fixtures[subtitleSlot];
      subtitlePath = await FixtureImports.copyIntoCurrentUserImports(
        container,
        subtitle,
        stem: '${scenario.name}_subtitle',
      );
      subtitleLines = _requiredSubtitleLines(subtitle.expected);
      subtitleCues = _subtitleCues(subtitle.expected, subtitleLines);
      await container
          .read(resonanceRepositoryProvider)
          .insertSubtitle(
            SubtitleRef(
              id: 0,
              entryId: entryId,
              language: 'default',
              filePath: subtitlePath,
              format: SubtitleFormat.values.byName(plan.subtitleFormat!),
            ),
          );
    }

    return PreparedResonanceFixture(
      entryId: entryId,
      fixtures: fixtures.fixtures,
      audioPath: audioPath,
      subtitlePath: subtitlePath,
      subtitleLines: subtitleLines,
      subtitleCues: subtitleCues,
    );
  }

  static List<String> _requiredSubtitleLines(Map<String, Object?> expected) {
    final lines = expected['lines'];
    if (lines is! List || lines.whereType<String>().isEmpty) {
      throw StateError(
        'resonancePlay07Subtitle 需要 profile.expected.lines 提供至少一条字幕文本。',
      );
    }
    if (lines.any((line) => line is! String || line.trim().isEmpty)) {
      throw StateError('resonancePlay07Subtitle 的 expected.lines 必须全为非空字符串。');
    }
    return lines.cast<String>();
  }

  static List<SubtitleCueExpectation> _subtitleCues(
    Map<String, Object?> expected,
    List<String> fallbackLines,
  ) {
    final raw = expected['cues'];
    if (raw == null) {
      return [SubtitleCueExpectation(atMs: 0, text: fallbackLines.first)];
    }
    if (raw is! List || raw.isEmpty) {
      throw StateError('resonancePlay07Subtitle 的 expected.cues 必须是非空数组。');
    }
    return raw
        .map((item) {
          if (item is! Map || item['atMs'] is! int || item['text'] is! String) {
            throw StateError('expected.cues 每项必须含整数 atMs 和非空 text。');
          }
          final text = item['text'] as String;
          if ((item['atMs'] as int) < 0 || text.trim().isEmpty) {
            throw StateError('expected.cues 的 atMs 必须非负且 text 必须非空。');
          }
          return SubtitleCueExpectation(atMs: item['atMs'] as int, text: text);
        })
        .toList(growable: false);
  }
}

/// fixture 进入产品的边界。
///
/// 现有真实媒体场景的准备边界。
///
/// 当前注册的三个场景均验证导入后的播放器/字幕状态，因而使用 `directDb`。
/// 新增 `throughImportUi` 场景时必须同时提供真实 picker/UI 执行器；不预留一个
/// 会在运行时失败的枚举值。
enum FixturePreparationMode { directDb }

/// 共振领域对共享 fixture 场景的准备计划。
///
/// 新增音频、视频或封面场景时只登记计划并组合已有准备步骤，不在准备器里扩张
/// `switch`。媒体复制由 [FixtureImports] 负责，数据关联由本类负责。
class ResonanceFixturePlan {
  const ResonanceFixturePlan({
    required this.mode,
    required this.audioSlot,
    this.subtitleSlot,
    this.subtitleFormat,
  });

  final FixturePreparationMode mode;
  final PatrolFixtureSlot audioSlot;
  final PatrolFixtureSlot? subtitleSlot;
  final String? subtitleFormat;

  static const _plans = <PatrolFixtureScenario, ResonanceFixturePlan>{
    PatrolFixtureScenario.resonancePlay02: ResonanceFixturePlan(
      mode: FixturePreparationMode.directDb,
      audioSlot: PatrolFixtureSlot.resonancePlay02Audio,
    ),
    PatrolFixtureScenario.resonancePlay04: ResonanceFixturePlan(
      mode: FixturePreparationMode.directDb,
      audioSlot: PatrolFixtureSlot.resonancePlay04Audio,
    ),
    PatrolFixtureScenario.resonancePlay07: ResonanceFixturePlan(
      mode: FixturePreparationMode.directDb,
      audioSlot: PatrolFixtureSlot.resonancePlay07Audio,
      subtitleSlot: PatrolFixtureSlot.resonancePlay07Subtitle,
      subtitleFormat: 'lrc',
    ),
  };

  static ResonanceFixturePlan forScenario(PatrolFixtureScenario scenario) {
    final plan = _plans[scenario];
    if (plan == null) {
      throw StateError('共振领域尚未登记 fixture 场景 "${scenario.name}" 的准备计划。');
    }
    return plan;
  }
}

class PreparedResonanceFixture {
  const PreparedResonanceFixture({
    required this.entryId,
    required this.fixtures,
    required this.audioPath,
    required this.subtitlePath,
    required this.subtitleLines,
    required this.subtitleCues,
  });

  final int entryId;
  final List<ResolvedFixture> fixtures;
  final String audioPath;
  final String? subtitlePath;
  final List<String> subtitleLines;
  final List<SubtitleCueExpectation> subtitleCues;
}

class SubtitleCueExpectation {
  const SubtitleCueExpectation({required this.atMs, required this.text});
  final int atMs;
  final String text;
}
