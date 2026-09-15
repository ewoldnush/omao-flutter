import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/services/subtitle_resource_import_service.dart';
import 'package:omao_app/features/resonance/application/services/subtitle_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late TestResources resources;
  late Directory root;
  late ResonanceRepositoryImpl repository;
  late SubtitleResourceImportService service;
  late int entryId;

  setUp(() async {
    resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    root = await resources.temporaryDirectory(
      '.subtitle_resource_import_test_',
      parent: Directory.current,
    );
    repository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(
        importDirectory: '${root.path}/imports',
        userRoot: root.path,
      ),
    );
    entryId = await repository.insertEntry(
      AudioEntry(id: 0, title: '导入字幕', filePath: '${root.path}/audio.wav'),
    );
    service = SubtitleResourceImportService(
      repository: repository,
      subtitleService: SubtitleService(),
    );
  });

  tearDown(() => resources.dispose());

  test(
    'resonance.subtitle-import.shared-flow.replaces-and-refreshes-entry',
    () async {
      final old = File('${root.path}/imports/old.lrc');
      await old.parent.create(recursive: true);
      await old.writeAsString('[00:01.00]旧字幕');
      await repository.insertSubtitle(
        SubtitleRef(
          id: 0,
          entryId: entryId,
          language: 'default',
          filePath: old.path,
        ),
      );

      await service.importPickedFile(
        entryId: entryId,
        importDirectory: '${root.path}/imports',
        allowedExtensions: const {'lrc'},
        file: PlatformFile(
          name: '同名字幕.lrc',
          size: 18,
          bytes: Uint8List.fromList(utf8.encode('[00:02.00]新字幕')),
        ),
      );

      final subtitles = await repository.getSubtitlesForEntry(entryId);
      expect(subtitles, hasLength(1));
      expect(
        subtitles.single.filePath,
        startsWith('${root.path}/imports/entries/$entryId/subtitle/'),
      );
      expect(
        await File(subtitles.single.filePath).readAsString(),
        '[00:02.00]新字幕',
      );
      expect(await old.exists(), isFalse);
    },
  );

  test(
    'resonance.subtitle-import.shared-flow.rejects-invalid-format',
    () async {
      await expectLater(
        service.importPickedFile(
          entryId: entryId,
          importDirectory: '${root.path}/imports',
          allowedExtensions: const {'lrc'},
          file: PlatformFile(
            name: 'not-subtitle.txt',
            size: 3,
            bytes: Uint8List.fromList(utf8.encode('txt')),
          ),
        ),
        throwsA(isA<UnsupportedSubtitleImportFormat>()),
      );
    },
  );
}
