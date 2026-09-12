import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/storage/media_path_migration.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:path/path.dart' as p;

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  group('core.storage.media-path.migration', () {
    late TestDatabase database;
    late Directory root;
    late MediaPathResolver resolver;
    late TestResources resources;

    setUp(() async {
      resources = TestResources();
      database = resources.own(TestDatabase(), (database) => database.close());
      root = await resources.temporaryDirectory('omao_path_migration_');
      final imports = p.join(root.path, 'imports');
      await Directory(imports).create(recursive: true);
      resolver = MediaPathResolver(
        importDirectory: imports,
        userRoot: root.path,
      );
    });

    tearDown(() => resources.dispose());

    test('repairs-stored-and-is-idempotent', () async {
      final paths = <String, String>{
        'audio': p.join(resolver.importDirectory, 'music', 'song.mp3'),
        'cover': p.join(resolver.importDirectory, 'covers', 'song.jpg'),
        'signal': p.join(resolver.importDirectory, 'signals', 'song.json'),
        'subtitle': p.join(resolver.importDirectory, 'subtitles', 'song.srt'),
        'script': p.join(resolver.importDirectory, 'scripts', 'song.json'),
      };
      for (final path in paths.values) {
        await File(path).create(recursive: true);
      }

      final entryId = await database.db.resonanceDao.insertEntry(
        AudioEntriesCompanion.insert(
          title: '旧路径音声',
          filePath: paths['audio']!,
          coverPath: Value(paths['cover']),
          signalFilePath: Value(paths['signal']),
        ),
      );
      await database.db.resonanceDao.insertCollection(
        AudioCollectionsCompanion.insert(
          title: '旧路径合集',
          coverPath: Value(paths['cover']),
        ),
      );
      await database.db.resonanceDao.insertSubtitle(
        SubtitlesCompanion.insert(
          entryId: entryId,
          language: 'zh',
          filePath: paths['subtitle']!,
        ),
      );
      await database.db.resonanceDao.insertSignalFile(
        SignalFilesCompanion.insert(
          entryId: entryId,
          filePath: paths['signal']!,
        ),
      );
      await database.db.resonanceDao.insertScriptFile(
        ScriptFilesCompanion.insert(
          entryId: entryId,
          filePath: paths['script']!,
        ),
      );

      expect(
        await MediaPathMigration.repairStoredPaths(
          database.db.resonanceDao,
          resolver,
        ),
        5,
      );
      expect(
        await MediaPathMigration.repairStoredPaths(
          database.db.resonanceDao,
          resolver,
        ),
        0,
      );

      final entry = await database.db.resonanceDao.getEntry(entryId);
      expect(entry?.filePath, p.join('music', 'song.mp3'));
      expect(entry?.coverPath, p.join('covers', 'song.jpg'));
      expect(entry?.signalFilePath, p.join('signals', 'song.json'));
      expect(
        (await database.db.resonanceDao.getAllSubtitles()).single.filePath,
        p.join('subtitles', 'song.srt'),
      );
      expect(
        (await database.db.resonanceDao.getAllSignalFiles()).single.filePath,
        p.join('signals', 'song.json'),
      );
      expect(
        (await database.db.resonanceDao.getAllScriptFiles()).single.filePath,
        p.join('scripts', 'song.json'),
      );
    });
  });
}
