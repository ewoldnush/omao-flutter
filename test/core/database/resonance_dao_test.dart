import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
  });

  tearDown(() => resources.dispose());

  group('core.database.resonance.entry', () {
    test('write-read.persists', () async {
      final firstId = await _insertEntry(database, '原始条目');
      final secondId = await _insertEntry(database, '另一条目');
      final original = (await database.db.resonanceDao.getEntry(firstId))!;

      expect(await database.db.resonanceDao.getEntriesByIds([]), isEmpty);
      expect(
        (await database.db.resonanceDao.getEntriesByIds([
          firstId,
          secondId,
        ])).map((entry) => entry.id),
        containsAll([firstId, secondId]),
      );
      expect(
        await database.db.resonanceDao.updateEntry(
          original.copyWith(title: '更新后的条目').toCompanion(true),
        ),
        isTrue,
      );
      expect(
        (await database.db.resonanceDao.getEntry(firstId))!.title,
        '更新后的条目',
      );

      await database.db.resonanceDao.deleteEntries([]);
      await database.db.resonanceDao.deleteEntry(firstId);
      expect(await database.db.resonanceDao.getEntry(firstId), isNull);
      expect(await database.db.resonanceDao.getEntry(secondId), isNotNull);
    });

    test('watch.emits-current-records', () async {
      expect(await database.db.resonanceDao.watchAllEntries().first, isEmpty);
      final afterInsert =
          database.db.resonanceDao.watchAllEntries().skip(1).first;
      final id = await _insertEntry(database, '初始标题');
      expect((await afterInsert).single.title, '初始标题');
      final entry = (await database.db.resonanceDao.getEntry(id))!;
      final afterUpdate =
          database.db.resonanceDao.watchAllEntries().skip(1).first;
      await database.db.resonanceDao.updateEntry(
        entry.copyWith(title: '更新标题').toCompanion(true),
      );
      expect((await afterUpdate).single.title, '更新标题');
      final afterDelete =
          database.db.resonanceDao.watchAllEntries().skip(1).first;
      await database.db.resonanceDao.deleteEntry(id);
      expect(await afterDelete, isEmpty);
    });

    test('delete-completely.cleans-relations', () async {
      final targetId = await _insertEntry(database, '待清理');
      final retainedId = await _insertEntry(database, '保留条目');
      final collectionId = await database.db.resonanceDao.insertCollection(
        AudioCollectionsCompanion.insert(title: '合集'),
      );
      final playlistId = await database.db
          .into(database.db.playlists)
          .insert(PlaylistsCompanion.insert(name: '播放列表'));
      await database.db.resonanceDao.addEntryToCollection(
        targetId,
        collectionId,
      );
      await database.db
          .into(database.db.playlistItems)
          .insert(
            PlaylistItemsCompanion.insert(
              playlistId: playlistId,
              entryId: targetId,
            ),
          );
      await database.db.resonanceDao.insertSubtitle(
        SubtitlesCompanion.insert(
          entryId: targetId,
          language: 'zh',
          filePath: 'subtitle.srt',
        ),
      );
      await database.db.resonanceDao.insertSignalFile(
        SignalFilesCompanion.insert(entryId: targetId, filePath: 'signal.json'),
      );
      await database.db.resonanceDao.insertScriptFile(
        ScriptFilesCompanion.insert(entryId: targetId, filePath: 'script.txt'),
      );

      await database.db.resonanceDao.deleteEntriesCompletely([]);
      await database.db.resonanceDao.deleteEntriesCompletely([targetId]);

      expect(await database.db.resonanceDao.getEntry(targetId), isNull);
      expect(await database.db.resonanceDao.getEntry(retainedId), isNotNull);
      expect(
        await database.db.resonanceDao.getEntriesForCollection(collectionId),
        isEmpty,
      );
      expect(
        await (database.db.select(database.db.playlistItems)
          ..where((item) => item.entryId.equals(targetId))).get(),
        isEmpty,
      );
      expect(
        await database.db.resonanceDao.getSubtitlesForEntry(targetId),
        isEmpty,
      );
      expect(
        await database.db.resonanceDao.getSignalFileForEntry(targetId),
        isNull,
      );
      expect(
        await database.db.resonanceDao.getScriptFileForEntry(targetId),
        isNull,
      );
    });
  });

  group('core.database.resonance.collection', () {
    test('membership.orders-and-deduplicates', () async {
      final first = await _insertEntry(database, '第一条');
      final second = await _insertEntry(database, '第二条');
      final third = await _insertEntry(database, '第三条');
      final collectionId = await database.db.resonanceDao.insertCollection(
        AudioCollectionsCompanion.insert(title: '排序合集'),
      );

      await database.db.resonanceDao.addEntryToCollection(first, collectionId);
      await database.db.resonanceDao.addEntriesToCollection([
        first,
        second,
        third,
      ], collectionId);
      await database.db.resonanceDao.addEntriesToCollection([], collectionId);
      expect(
        (await database.db.resonanceDao.getEntriesForCollection(
          collectionId,
        )).map((entry) => entry.id),
        [first, second, third],
      );

      await database.db.resonanceDao.reorderEntriesInCollection(collectionId, [
        third,
        first,
        second,
      ]);
      expect(
        (await database.db.resonanceDao.getEntriesForCollection(
          collectionId,
        )).map((entry) => entry.id),
        [third, first, second],
      );
    });

    test('watch.emits-current-records', () async {
      expect(
        await database.db.resonanceDao.watchAllCollections().first,
        isEmpty,
      );
      final afterInsert =
          database.db.resonanceDao.watchAllCollections().skip(1).first;
      final id = await database.db.resonanceDao.insertCollection(
        AudioCollectionsCompanion.insert(title: '初始合集'),
      );
      expect((await afterInsert).single.title, '初始合集');
      final collection = (await database.db.resonanceDao.getCollection(id))!;
      final afterUpdate =
          database.db.resonanceDao.watchAllCollections().skip(1).first;
      await database.db.resonanceDao.updateCollection(
        collection.copyWith(title: '更新合集').toCompanion(true),
      );
      expect((await afterUpdate).single.title, '更新合集');
      final afterDelete =
          database.db.resonanceDao.watchAllCollections().skip(1).first;
      await database.db.resonanceDao.deleteCollection(id);
      expect(await afterDelete, isEmpty);
    });
  });
}

Future<int> _insertEntry(TestDatabase database, String title) {
  return database.db.resonanceDao.insertEntry(
    AudioEntriesCompanion.insert(
      title: title,
      filePath: '$title.mp3',
      durationMs: const Value(1000),
    ),
  );
}
