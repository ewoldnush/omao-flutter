import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_collection.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late Directory files;
  late ResonanceRepositoryImpl repository;
  late TestResources resources;

  setUp(() async {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    files = await resources.temporaryDirectory(
      '.resonance_repository_test_',
      parent: Directory.current,
    );
    final imports = Directory('${files.path}/imports')..createSync();
    repository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(importDirectory: imports.path, userRoot: files.path),
    );
  });

  tearDown(() => resources.dispose());

  test('resonance.collection.entry-displays-metadata', () async {
    final entryId = await repository.insertEntry(
      AudioEntry(
        id: 0,
        title: '夜行电台',
        filePath: _path(files, 'imports/audio.mp3'),
        coverPath: _path(files, 'imports/cover.jpg'),
        durationMs: 123456,
        mediaType: 'audio',
        artist: '测试艺人',
        album: '测试专辑',
      ),
    );
    final collectionId = await repository.createCollection(
      const AudioCollection(id: 0, title: '收藏合集', description: '描述'),
    );
    await repository.addEntryToCollection(entryId, collectionId);

    final allEntry = (await repository.getAllEntries()).single;
    final collectionEntry =
        (await repository.getEntriesForCollection(collectionId)).single;
    expect(allEntry, collectionEntry);
    expect(allEntry.title, '夜行电台');
    expect(allEntry.durationMs, 123456);
    expect(allEntry.artist, '测试艺人');
    expect(allEntry.album, '测试专辑');
    expect(allEntry.coverPath, _path(files, 'imports/cover.jpg'));
    final storedCollection = await repository.getCollection(collectionId);
    expect(storedCollection!.title, '收藏合集');
    expect(storedCollection.entryIds, [entryId]);
    expect(storedCollection.entryCount, 1);
  });

  test('resonance.audio.create-persists', () async {
    final createdAt = DateTime(2026, 9, 13, 11, 15);
    final entryId = await repository.insertEntry(
      AudioEntry(
        id: 0,
        title: '持久化音声',
        filePath: _path(files, 'imports/persisted.mp3'),
        durationMs: 65432,
        artist: '测试艺人',
        album: '测试专辑',
        createdAt: createdAt,
      ),
    );

    expect(
      await repository.getEntry(entryId),
      AudioEntry(
        id: entryId,
        title: '持久化音声',
        filePath: _path(files, 'imports/persisted.mp3'),
        durationMs: 65432,
        artist: '测试艺人',
        album: '测试专辑',
        createdAt: createdAt,
      ),
    );
  });

  test('resonance.collection.create-persists', () async {
    final first = await _createCollection(repository, '第一合集');
    final second = await _createCollection(repository, '第二合集');

    expect((await repository.getCollection(first))!.title, '第一合集');
    expect((await repository.getCollection(second))!.title, '第二合集');
    expect((await repository.getAllCollections()).map((item) => item.id), [
      first,
      second,
    ]);
  });

  test('resonance.collection.add-entry', () async {
    final entryId = await _insertEntry(repository, '待添加条目');
    final collectionId = await _createCollection(repository, '目标合集');

    await repository.addEntryToCollection(entryId, collectionId);

    expect(
      (await repository.getEntriesForCollection(
        collectionId,
      )).map((entry) => entry.id),
      [entryId],
    );
  });

  test('resonance.collection.add-entry-idempotent', () async {
    final entryId = await _insertEntry(repository, '重复条目');
    final collectionId = await _createCollection(repository, '去重合集');

    await repository.addEntryToCollection(entryId, collectionId);
    await repository.addEntryToCollection(entryId, collectionId);
    await repository.addEntriesToCollection([entryId, entryId], collectionId);

    final collection = await repository.getCollection(collectionId);
    expect(collection!.entryIds, [entryId]);
    expect(collection.entryCount, 1);
  });

  test('resonance.collection.picker-membership-state', () async {
    final first = await _insertEntry(repository, '第一条目');
    final second = await _insertEntry(repository, '第二条目');
    final both = await _createCollection(repository, '都已添加');
    final onlyFirst = await _createCollection(repository, '仅第一条目');
    final empty = await _createCollection(repository, '未添加');
    await repository.addEntriesToCollection([first, second], both);
    await repository.addEntryToCollection(first, onlyFirst);

    expect(await repository.getCollectionIdsContainingAllEntries([first]), {
      both,
      onlyFirst,
    });
    expect(
      await repository.getCollectionIdsContainingAllEntries([first, second]),
      {both},
    );
    expect(await repository.getCollectionIdsContainingAllEntries([second]), {
      both,
    });
    expect(
      await repository.getCollectionIdsContainingAllEntries([first, second]),
      isNot(contains(empty)),
    );
  });

  test('resonance.collection.batch-add-missing-only', () async {
    final first = await _insertEntry(repository, '批量一');
    final second = await _insertEntry(repository, '批量二');
    final third = await _insertEntry(repository, '批量三');
    final collectionId = await _createCollection(repository, '批量合集');
    await repository.addEntryToCollection(first, collectionId);

    await repository.addEntriesToCollection([
      first,
      second,
      third,
    ], collectionId);
    expect(
      (await repository.getEntriesForCollection(collectionId)).map((e) => e.id),
      [first, second, third],
    );
  });

  test('resonance.collection.remove-preserves-entry-data', () async {
    final entryId = await _insertEntry(repository, '保留条目');
    final first = await _createCollection(repository, '合集一');
    final second = await _createCollection(repository, '合集二');
    await repository.addEntryToCollection(entryId, first);
    await repository.addEntryToCollection(entryId, second);

    await repository.removeEntryFromCollection(entryId, first);
    expect(await repository.getEntry(entryId), isNotNull);
    expect((await repository.getEntriesForCollection(first)), isEmpty);
    expect(
      (await repository.getEntriesForCollection(second)).single.id,
      entryId,
    );
    expect((await repository.getAllEntries()).single.id, entryId);
  });

  test('resonance.collection.delete-cleans-links', () async {
    final entryId = await _insertEntry(repository, '合集删除后仍存在');
    final collectionId = await _createCollection(repository, '待删除合集');
    await repository.addEntryToCollection(entryId, collectionId);

    await repository.deleteCollection(collectionId);

    expect(await repository.getCollection(collectionId), isNull);
    expect(await repository.getEntry(entryId), isNotNull);
    expect(await repository.getAllEntries(), hasLength(1));
  });

  test('resonance.entry.delete-completely-cleans-media', () async {
    final audio = await _createFile(files, 'audio.mp3');
    final cover = await _createFile(files, 'cover.jpg');
    final subtitle = await _createFile(files, 'subtitle.srt');
    final signal = await _createFile(files, 'signal.json');
    final script = await _createFile(files, 'script.txt');
    final entryId = await repository.insertEntry(
      AudioEntry(
        id: 0,
        title: '待删除',
        filePath: audio.path,
        coverPath: cover.path,
        signalFilePath: signal.path,
      ),
    );
    await repository.insertSubtitle(
      SubtitleRef(
        id: 0,
        entryId: entryId,
        language: 'zh',
        filePath: subtitle.path,
      ),
    );
    await repository.insertSignalFile(entryId, signal.path);
    await repository.insertScriptFile(entryId, script.path);
    final first = await _createCollection(repository, '删除关联一');
    final second = await _createCollection(repository, '删除关联二');
    await repository.addEntryToCollection(entryId, first);
    await repository.addEntryToCollection(entryId, second);

    await repository.deleteEntryCompletely(entryId);

    expect(await repository.getEntry(entryId), isNull);
    expect(await repository.getSubtitlesForEntry(entryId), isEmpty);
    expect(await repository.getSignalFilePathForEntry(entryId), isNull);
    expect(await repository.getScriptFilePathForEntry(entryId), isNull);
    expect(await repository.getEntriesForCollection(first), isEmpty);
    expect(await repository.getEntriesForCollection(second), isEmpty);
    expect(await audio.exists(), isFalse);
    expect(await cover.exists(), isFalse);
    expect(await subtitle.exists(), isFalse);
    expect(await signal.exists(), isFalse);
    expect(await script.exists(), isFalse);
  });

  test('resonance.entry.rename-propagates', () async {
    final entryId = await _insertEntry(repository, '旧名称');
    final first = await _createCollection(repository, '重命名合集一');
    final second = await _createCollection(repository, '重命名合集二');
    await repository.addEntryToCollection(entryId, first);
    await repository.addEntryToCollection(entryId, second);

    final entry = (await repository.getEntry(entryId))!;
    await repository.updateEntry(entry.copyWith(title: '新名称'));

    expect((await repository.getAllEntries()).single.title, '新名称');
    expect(
      (await repository.getEntriesForCollection(first)).single.title,
      '新名称',
    );
    expect(
      (await repository.getEntriesForCollection(second)).single.title,
      '新名称',
    );
  });
}

Future<int> _insertEntry(ResonanceRepositoryImpl repository, String title) =>
    repository.insertEntry(
      AudioEntry(id: 0, title: title, filePath: '$title.mp3'),
    );

Future<int> _createCollection(
  ResonanceRepositoryImpl repository,
  String title,
) => repository.createCollection(AudioCollection(id: 0, title: title));

String _path(Directory root, String relative) => '${root.path}/$relative';

Future<File> _createFile(Directory root, String name) async {
  final file = File('${root.path}/imports/$name');
  await file.parent.create(recursive: true);
  return file..writeAsStringSync('fixture');
}
