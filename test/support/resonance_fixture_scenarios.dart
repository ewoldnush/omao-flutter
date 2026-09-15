import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:omao_app/features/resonance/application/services/resource_import_file_storage.dart';
import 'package:omao_app/features/resonance/application/services/subtitle_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';
import 'package:omao_app/features/resonance/domain/repositories/resonance_repository.dart';
import 'package:path/path.dart' as p;

import '../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'fixture_test_store.dart';
import 'test_resources.dart';

/// 普通 Flutter 测试将真实共振 fixture 放入一次性用户 imports 目录的准备器。
///
/// 测试只声明 [FlutterFixtureScenario]；profile 路径、SHA 和文件选择均由
/// [FixtureTestStore] 与共享协议处理。当前已注册的场景均采用直接入库模式，
/// 真正的平台选文件和音频解码仍留给 Patrol。
abstract final class ResonanceFixtureScenarios {
  /// 创建一例测试独占的 imports 根目录，并注册到 [resources] 的清理队列。
  static Future<Directory> createImportDirectory(
    TestResources resources,
  ) async {
    final root = await resources.temporaryDirectory(
      '.resonance_real_fixture_',
      parent: Directory.current,
    );
    final imports = Directory(p.join(root.path, 'imports'));
    await imports.create(recursive: true);
    return imports;
  }

  /// 准备一个已注册的共振播放场景。
  ///
  /// 音频复制到 imports 根目录；字幕通过正式的 [ResourceImportFileStorage]
  /// 写入 entry-scoped 目录，然后由 [ResonanceRepository] 建立关联。
  static Future<PreparedResonanceFixture> preparePlayback({
    required FixtureTestStore fixtureStore,
    required FlutterFixtureScenario scenario,
    required ResonanceRepository repository,
    required Directory importDirectory,
    ResourceImportFileStorage? resourceStorage,
    SubtitleService? subtitleService,
  }) async {
    final plan = ResonanceFixturePlan.forScenario(scenario);
    final fixtures = await fixtureStore.requireScenario(scenario);
    final audio = fixtures[plan.audioSlot];
    final audioPath = await _copyAudioIntoImports(
      importDirectory: importDirectory,
      fixture: audio,
      stem: '${scenario.name}_audio',
    );
    final entryId = await repository.insertEntry(
      AudioEntry(
        id: 0,
        title: 'Fixture ${scenario.name}',
        filePath: audioPath,
        mediaType: 'audio',
      ),
    );
    final entry = (await repository.getEntry(entryId))!;

    SubtitleRef? subtitle;
    ParsedSubtitle? parsedSubtitle;
    if (plan.subtitleSlot case final subtitleSlot?) {
      final fixture = fixtures[subtitleSlot];
      final file = fixture.file;
      final subtitlePath = await (resourceStorage ??
              ResourceImportFileStorage())
          .copyToEntryDirectory(
            importDirectory: importDirectory.path,
            entryId: entryId,
            resourceType: 'subtitle',
            file: PlatformFile(
              name: p.basename(fixture.sourcePath),
              path: file.path,
              size: await file.length(),
            ),
          );
      subtitle = SubtitleRef(
        id: 0,
        entryId: entryId,
        language: 'default',
        filePath: subtitlePath,
        format: SubtitleFormat.values.byName(plan.subtitleFormat!),
      );
      final subtitleId = await repository.insertSubtitle(subtitle);
      subtitle = subtitle.copyWith(id: subtitleId);
      final service = subtitleService ?? SubtitleService();
      parsedSubtitle = service.parse(
        subtitle,
        await service.readTextFile(subtitlePath),
      );
    }

    return PreparedResonanceFixture(
      entry: entry,
      fixtures: fixtures,
      audioPath: audioPath,
      subtitle: subtitle,
      parsedSubtitle: parsedSubtitle,
    );
  }

  static Future<String> _copyAudioIntoImports({
    required Directory importDirectory,
    required ResolvedFlutterFixture fixture,
    required String stem,
  }) async {
    final extension = p.extension(fixture.sourcePath).toLowerCase();
    if (extension.isEmpty) {
      throw StateError('fixture 原始路径 "${fixture.sourcePath}" 缺少文件扩展名。');
    }
    final destination = File(p.join(importDirectory.path, '$stem$extension'));
    final sink = destination.openWrite();
    try {
      await sink.addStream(fixture.file.openRead());
    } finally {
      await sink.close();
    }
    return destination.path;
  }
}

/// 共振领域对共享 fixture 场景的准备计划。
class ResonanceFixturePlan {
  const ResonanceFixturePlan({
    required this.audioSlot,
    this.subtitleSlot,
    this.subtitleFormat,
  });

  final FlutterFixtureSlot audioSlot;
  final FlutterFixtureSlot? subtitleSlot;
  final String? subtitleFormat;

  static const _plans = <FlutterFixtureScenario, ResonanceFixturePlan>{
    FlutterFixtureScenario.resonancePlayback: ResonanceFixturePlan(
      audioSlot: FlutterFixtureSlot.resonancePlaybackAudio,
      subtitleSlot: FlutterFixtureSlot.resonancePlaybackSubtitle,
      subtitleFormat: 'lrc',
    ),
  };

  static ResonanceFixturePlan forScenario(FlutterFixtureScenario scenario) {
    final plan = _plans[scenario];
    if (plan == null) {
      throw StateError('共振领域尚未登记 fixture 场景 "${scenario.name}"。');
    }
    return plan;
  }
}

/// 已复制进测试私有 imports 目录并完成数据库关联的真实 fixture。
class PreparedResonanceFixture {
  const PreparedResonanceFixture({
    required this.entry,
    required this.fixtures,
    required this.audioPath,
    required this.subtitle,
    required this.parsedSubtitle,
  });

  final AudioEntry entry;
  final ResolvedFlutterFixtureScenario fixtures;
  final String audioPath;
  final SubtitleRef? subtitle;
  final ParsedSubtitle? parsedSubtitle;
}
