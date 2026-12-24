import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart' as db;
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:omao_app/features/resonance/data/import_transaction_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/import_transaction_contract.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../support/test_database.dart';

void main() {
  late TestDatabase database;
  late ImportTransactionRepositoryImpl repository;

  setUp(() {
    database = TestDatabase();
    repository = ImportTransactionRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(importDirectory: '/user/imports', userRoot: '/user'),
      UserDatabaseWriteCoordinator(),
    );
  });
  tearDown(() => database.close());

  PreparedImportBatch batch() => PreparedImportBatch(
    batchId: 'batch',
    storageEpoch: 1,
    items: [
      PreparedImportItem(
        itemId: 'one',
        entry: const AudioEntry(
          id: 0,
          title: 'One',
          filePath: '/user/imports/one.mp3',
        ),
        resources: const [
          PreparedImportResource(
            kind: ImportResourceKind.subtitle,
            filePath: '/user/imports/one.srt',
            language: 'default',
            subtitleFormat: SubtitleFormat.srt,
          ),
          PreparedImportResource(
            kind: ImportResourceKind.signal,
            filePath: '/user/imports/one.json',
          ),
          PreparedImportResource(
            kind: ImportResourceKind.script,
            filePath: '/user/imports/one.txt',
          ),
          PreparedImportResource(
            kind: ImportResourceKind.cover,
            filePath: '/user/imports/one.jpg',
          ),
        ],
      ),
    ],
  );

  test('resonance.import.transaction.persists-resources', () async {
    final result = await repository.persistBatch(batch(), beforeCommit: () {});
    expect(result.single.itemId, 'one');
    final refs = await repository.allFileReferences();
    expect(refs.map((r) => r.storedPath).toSet(), {
      'one.mp3',
      'one.srt',
      'one.json',
      'one.txt',
      'one.jpg',
    });
    expect(
      (await repository.referencesForMediaPaths([
        '/user/imports/one.mp3',
      ]))['/user/imports/one.mp3'],
      hasLength(1),
    );
    final snapshots = await repository.snapshotsForMediaPaths([
      '/user/imports/one.mp3',
    ]);
    expect(snapshots['/user/imports/one.mp3']!.single.resources, hasLength(4));
  });

  test(
    'resonance.import.transaction.rollback-preserves-empty-database',
    () async {
      await expectLater(
        repository.persistBatch(
          batch(),
          beforeCommit: () => throw const ImportTransactionCancelled(),
        ),
        throwsA(
          isA<ImportTransactionFailure>().having(
            (e) => e.kind,
            'kind',
            ImportTransactionFailureKind.cancelled,
          ),
        ),
      );
      expect(await database.db.resonanceDao.getAllEntries(), isEmpty);
      expect(await repository.allFileReferences(), isEmpty);
    },
  );

  test('resonance.import.transaction.child-failure-rolls-back-batch', () async {
    await database.db.customStatement(
      'CREATE TRIGGER fail_script BEFORE INSERT ON script_files '
      "BEGIN SELECT RAISE(ABORT, 'script failure'); END",
    );
    await expectLater(
      repository.persistBatch(batch(), beforeCommit: () {}),
      throwsA(
        isA<ImportTransactionFailure>().having(
          (e) => e.kind,
          'kind',
          ImportTransactionFailureKind.aborted,
        ),
      ),
    );
    expect(await database.db.resonanceDao.getAllEntries(), isEmpty);
    expect(await repository.allFileReferences(), isEmpty);
  });

  test('resonance.import.transaction.busy-retries-after-rollback', () async {
    var attempts = 0;
    final result = await repository.persistBatch(
      batch(),
      beforeCommit: () {
        attempts++;
        if (attempts == 1) throw SqliteException(SqlError.SQLITE_BUSY, 'busy');
      },
    );
    expect(attempts, 2);
    expect(result, hasLength(1));
    expect(await database.db.resonanceDao.getAllEntries(), hasLength(1));
    expect(await repository.allFileReferences(), hasLength(5));
  });

  test('resonance.import.transaction.delete-removes-records-only', () async {
    final root = await Directory.systemTemp.createTemp('import_db_only_');
    addTearDown(() => root.delete(recursive: true));
    final imports = await Directory('${root.path}/imports').create();
    final audio = await File('${imports.path}/one.mp3').writeAsString('audio');
    final fileRepository = ImportTransactionRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(importDirectory: imports.path, userRoot: root.path),
      UserDatabaseWriteCoordinator(),
    );
    final input = PreparedImportBatch(
      batchId: 'b',
      storageEpoch: 1,
      items: [
        PreparedImportItem(
          itemId: 'one',
          entry: AudioEntry(id: 0, title: 'One', filePath: audio.path),
          resources: const [],
        ),
      ],
    );
    final result = await fileRepository.persistBatch(
      input,
      beforeCommit: () {},
    );
    final removed = await fileRepository.deleteEntries([result.single.entryId]);
    expect(removed.references, hasLength(1));
    expect(await fileRepository.allFileReferences(), isEmpty);
    expect(await audio.readAsString(), 'audio');
  });

  test('resonance.import.references.includes-legacy-and-collection', () async {
    await database.db.resonanceDao.insertEntry(
      db.AudioEntriesCompanion.insert(
        title: 'legacy',
        filePath: 'a.mp3',
        signalFilePath: const Value('legacy.json'),
      ),
    );
    await database.db.resonanceDao.insertCollection(
      db.AudioCollectionsCompanion.insert(
        title: 'collection',
        coverPath: const Value('shared.jpg'),
      ),
    );
    final refs = await repository.allFileReferences();
    expect(
      refs.map((r) => '${r.table}.${r.field}:${r.storedPath}'),
      containsAll([
        'audio_entries.filePath:a.mp3',
        'audio_entries.signalFilePath:legacy.json',
        'audio_collections.coverPath:shared.jpg',
      ]),
    );
  });

  test('resonance.import.transaction.replace-preserves-release-path', () async {
    final result = await repository.persistBatch(batch(), beforeCommit: () {});
    final removed = await repository.replaceResource(
      ownerId: result.single.entryId,
      kind: ImportResourceKind.script,
      newPath: '/user/imports/new.txt',
    );
    expect(removed.references.single.storedPath, 'one.txt');
    final refs = await repository.allFileReferences();
    expect(refs.any((r) => r.storedPath == 'new.txt'), isTrue);
    expect(refs.any((r) => r.storedPath == 'one.txt'), isFalse);
  });
}
