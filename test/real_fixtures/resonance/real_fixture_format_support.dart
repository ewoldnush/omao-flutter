import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:path/path.dart' as p;

import '../../support/test_resources.dart';
import '../../support/fixture_test_store.dart';
import '../../../test_support/fixtures/flutter_fixture_protocol.dart';

Future<ResolvedFlutterFixture> requireFixture(FlutterFixtureSlot slot) =>
    FixtureTestStore(FixtureTestStoreConfig.fromEnvironment()).require(slot);

Future<ResolvedFlutterFixtureScenario> requireFixtureScenario(
  FlutterFixtureScenario scenario,
) => FixtureTestStore(
  FixtureTestStoreConfig.fromEnvironment(),
).requireScenario(scenario);

Future<File> copyFixture(
  ResolvedFlutterFixture fixture,
  Directory destinationDirectory,
  FlutterFixtureSlot slot,
) async {
  final extension = p.extension(fixture.sourcePath);
  if (extension.isEmpty) {
    throw StateError('fixture 槽 ${slot.name} 的 sourcePath 缺少文件扩展名。');
  }
  return fixture.file.copy(
    p.join(destinationDirectory.path, '${slot.name}$extension'),
  );
}

String fixtureExtension(FlutterFixtureSlot slot) => switch (slot) {
  FlutterFixtureSlot.resonanceFormatAudioMp3 => 'mp3',
  FlutterFixtureSlot.resonanceFormatAudioFlac => 'flac',
  FlutterFixtureSlot.resonanceFormatAudioWav => 'wav',
  FlutterFixtureSlot.resonanceFormatAudioAac => 'aac',
  FlutterFixtureSlot.resonanceFormatAudioM4a => 'm4a',
  FlutterFixtureSlot.resonanceFormatAudioOgg => 'ogg',
  FlutterFixtureSlot.resonanceFormatVideoMp4 => 'mp4',
  FlutterFixtureSlot.resonanceFormatVideoMov => 'mov',
  FlutterFixtureSlot.resonanceFormatVideoMkv => 'mkv',
  FlutterFixtureSlot.resonanceFormatVideoAvi => 'avi',
  FlutterFixtureSlot.resonanceFormatSubtitleSrt => 'srt',
  FlutterFixtureSlot.resonanceFormatSubtitleVtt => 'vtt',
  FlutterFixtureSlot.resonanceFormatSubtitleLrc => 'lrc',
  FlutterFixtureSlot.resonanceFormatSubtitleSub => 'sub',
  FlutterFixtureSlot.resonanceFormatSubtitleStl => 'stl',
  _ => throw ArgumentError.value(slot, 'slot'),
};

String? skipReasonForFixtureScenario(FlutterFixtureScenario scenario) {
  if (Platform.environment['OMAO_REAL_FIXTURES'] != '1') {
    return '真实 fixture 未启用；使用 bash scripts/flutter_fixture_test.sh 运行。';
  }
  final selected = Platform.environment['FLUTTER_FIXTURE_SCENARIOS'] ?? '';
  if (selected.trim().isEmpty) return null;
  final scenarios = selected.split(',').map((value) => value.trim()).toSet();
  if (!scenarios.contains(scenario.name)) return '本轮仅准备场景：$selected。';
  return null;
}

Future<void> expectFixtureClassifiesAsCover(FlutterFixtureSlot slot) async {
  final fixture = await requireFixture(slot);
  final resources = TestResources();
  addTearDown(resources.dispose);
  final importDirectory = await resources.temporaryDirectory(
    '.resonance_image_format_',
    parent: Directory.current,
  );
  final image = await copyFixture(fixture, importDirectory, slot);
  final preview = await ImportService(
    importDirectory: importDirectory.path,
  ).prepareFilesPreview([image.path]);

  expect(preview.items, hasLength(1));
  expect(preview.items.single.type, ImportPreviewItemType.cover);
  expect(preview.items.single.selectable, isTrue);
}
