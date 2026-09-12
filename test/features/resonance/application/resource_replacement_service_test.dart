import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/services/resource_replacement_service.dart';
import 'package:omao_app/features/resonance/application/services/subtitle_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late Directory files;
  late ResonanceRepositoryImpl repository;
  late ResourceReplacementService service;
  late int entryId;
  late int otherEntryId;
  late TestResources resources;

  setUp(() async {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    files = await resources.temporaryDirectory(
      '.resource_replacement_test_',
      parent: Directory.current,
    );
    repository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(
        importDirectory: '${files.path}/imports',
        userRoot: files.path,
      ),
    );
    service = ResourceReplacementService(
      repository: repository,
      subtitleService: SubtitleService(),
    );
    entryId = await repository.insertEntry(
      AudioEntry(id: 0, title: '资源替换测试', filePath: '${files.path}/audio.wav'),
    );
    otherEntryId = await repository.insertEntry(
      AudioEntry(id: 0, title: '另一首音频', filePath: '${files.path}/other.wav'),
    );
  });

  tearDown(() => resources.dispose());

  test('resonance.resource-replacement.subtitle-cleans-old-file', () async {
    final oldFile = await _write(files, 'old.srt', _srt('旧字幕'));
    final newFile = await _write(files, 'new.srt', _srt('新字幕'));
    await repository.insertSubtitle(
      SubtitleRef(
        id: 0,
        entryId: entryId,
        language: 'default',
        filePath: oldFile.path,
      ),
    );

    await service.replaceSubtitle(entryId: entryId, newPath: newFile.path);

    final subtitles = await repository.getSubtitlesForEntry(entryId);
    expect(subtitles, hasLength(1));
    expect(subtitles.single.filePath, newFile.path);
    expect(await oldFile.exists(), isFalse);
    expect(await newFile.exists(), isTrue);
  });

  test(
    'resonance.resource-replacement.invalid-subtitle-restores-old',
    () async {
      final oldFile = await _write(files, 'old.srt', _srt('旧字幕'));
      final invalidFile = await _write(files, 'invalid.srt', '不是字幕');
      await repository.insertSubtitle(
        SubtitleRef(
          id: 0,
          entryId: entryId,
          language: 'default',
          filePath: oldFile.path,
        ),
      );

      await expectLater(
        service.replaceSubtitle(entryId: entryId, newPath: invalidFile.path),
        throwsException,
      );

      final subtitles = await repository.getSubtitlesForEntry(entryId);
      expect(subtitles, hasLength(1));
      expect(subtitles.single.filePath, oldFile.path);
      expect(await oldFile.exists(), isTrue);
      expect(await invalidFile.exists(), isFalse);
    },
  );

  test('resonance.resource-replacement.script-cleans-old-file', () async {
    final oldFile = await _write(files, 'old.txt', '旧台本');
    final newFile = await _write(files, 'new.txt', '新台本');
    await repository.insertScriptFile(entryId, oldFile.path);

    await service.replaceScript(entryId: entryId, newPath: newFile.path);

    expect(await repository.getScriptFilePathForEntry(entryId), newFile.path);
    expect(await oldFile.exists(), isFalse);
    expect(await newFile.exists(), isTrue);
  });

  test('resonance.subtitle-import.replaces-active-entry', () async {
    final activeFile = await _write(files, 'active.lrc', '[00:01.00]当前音频');
    final otherFile = await _write(files, 'other.srt', _srt('其他音频'));
    await repository.insertSubtitle(
      SubtitleRef(
        id: 0,
        entryId: otherEntryId,
        language: 'default',
        filePath: otherFile.path,
      ),
    );

    await service.replaceSubtitle(entryId: entryId, newPath: activeFile.path);

    final activeSubtitles = await repository.getSubtitlesForEntry(entryId);
    final otherSubtitles = await repository.getSubtitlesForEntry(otherEntryId);
    expect(activeSubtitles.single.filePath, activeFile.path);
    expect(activeSubtitles.single.format, SubtitleFormat.lrc);
    expect(otherSubtitles.single.filePath, otherFile.path);
  });

  test('resonance.subtitle-import.invalid-format', () async {
    final invalidFile = await _write(files, 'not-subtitle.txt', 'plain text');

    await expectLater(
      service.replaceSubtitle(entryId: entryId, newPath: invalidFile.path),
      throwsException,
    );

    expect(await repository.getSubtitlesForEntry(entryId), isEmpty);
    expect(await invalidFile.exists(), isFalse);
  });

  test('resonance.script-import.replaces-active-entry', () async {
    final activeFile = await _write(files, 'active.md', '# 当前音频台本');
    final otherFile = await _write(files, 'other.md', '# 其他音频台本');
    await repository.insertScriptFile(otherEntryId, otherFile.path);

    await service.replaceScript(entryId: entryId, newPath: activeFile.path);

    expect(
      await repository.getScriptFilePathForEntry(entryId),
      activeFile.path,
    );
    expect(
      await repository.getScriptFilePathForEntry(otherEntryId),
      otherFile.path,
    );
  });
}

String _srt(String text) => '1\n00:00:00,000 --> 00:00:01,000\n$text\n';

Future<File> _write(Directory root, String name, String contents) async {
  final file = File('${root.path}/imports/$name');
  await file.parent.create(recursive: true);
  await file.writeAsString(contents);
  return file;
}
