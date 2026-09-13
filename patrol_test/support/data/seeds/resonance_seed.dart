import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';

/// 共振域的音声与合集预置。列表用例默认使用不存在的假文件路径；播放用例传入真实路径。
abstract final class ResonanceSeed {
  static Future<void> clear(ProviderContainer container) async {
    final db = container.read(appDatabaseProvider);
    await db.delete(db.entryCollectionCrossRef).go();
    await db.delete(db.audioCollections).go();
    await db.delete(db.audioEntries).go();
  }

  static Future<List<int>> seedEntries(
    ProviderContainer container, {
    int count = 3,
    List<String>? titles,
    List<String>? filePaths,
  }) async {
    await clear(container);
    return _insertEntries(container, count, titles, filePaths);
  }

  static Future<({int collectionId, List<int> entryIds})> seedCollection(
    ProviderContainer container, {
    String title = 'Patrol 测试合集',
    int entryCount = 2,
    List<String>? titles,
  }) async {
    await clear(container);
    final db = container.read(appDatabaseProvider);
    final entryIds = await _insertEntries(container, entryCount, titles, null);
    final collectionId = await db.resonanceDao.insertCollection(
      AudioCollectionsCompanion.insert(title: title),
    );
    await db.resonanceDao.addEntriesToCollection(entryIds, collectionId);
    return (collectionId: collectionId, entryIds: entryIds);
  }

  static Future<List<AudioEntry>> entries(ProviderContainer container) async {
    final rows = await container.read(appDatabaseProvider).resonanceDao.getAllEntries();
    return rows.toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  static Future<List<int>> entryIdsIn(
    ProviderContainer container,
    int collectionId,
  ) async {
    final rows = await container.read(appDatabaseProvider).resonanceDao.getEntriesForCollection(collectionId);
    return rows.map((row) => row.id).toList()..sort();
  }

  static Future<int> addCollection(
    ProviderContainer container, {
    required String title,
    List<int> entryIds = const [],
    DateTime? createdAt,
  }) async {
    final dao = container.read(appDatabaseProvider).resonanceDao;
    final id = await dao.insertCollection(
      AudioCollectionsCompanion.insert(
        title: title,
        createdAt: createdAt == null ? const Value.absent() : Value(createdAt),
      ),
    );
    if (entryIds.isNotEmpty) await dao.addEntriesToCollection(entryIds, id);
    return id;
  }

  static Future<List<AudioCollection>> collections(ProviderContainer container) async {
    final rows = await container.read(appDatabaseProvider).resonanceDao.getAllCollections();
    return rows.toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  static Future<List<int>> _insertEntries(
    ProviderContainer container,
    int count,
    List<String>? titles,
    List<String>? filePaths,
  ) async {
    final db = container.read(appDatabaseProvider);
    final ids = <int>[];
    final total = titles?.length ?? count;
    assert(filePaths == null || filePaths.length == total, 'filePaths 的数量必须与预置音声数量一致');
    final base = DateTime(2026, 1, 1);
    for (var i = 0; i < total; i++) {
      ids.add(await db.resonanceDao.insertEntry(
        AudioEntriesCompanion.insert(
          createdAt: Value(base.add(Duration(minutes: i))),
          title: titles?[i] ?? '测试音声 ${i + 1}',
          filePath: filePaths?[i] ?? '/patrol/test/audio_${i + 1}.mp3',
          durationMs: const Value(60000),
        ),
      ));
    }
    return ids;
  }
}

/// 播放列表是内存状态，不能通过 Drift 预置。
abstract final class PlaylistSeed {
  static Future<List<String>> seed(
    ProviderContainer container, {
    int count = 3,
    List<String>? filePaths,
  }) async {
    final entryIds = await ResonanceSeed.seedEntries(container, count: count, filePaths: filePaths);
    final entries = await container.read(resonanceRepositoryProvider).getAllEntries();
    container.read(playerStateNotifierProvider);
    final notifier = container.read(playerStateNotifierProvider.notifier);
    final byId = {for (final entry in entries) entry.id: entry};
    for (final id in entryIds) {
      final entry = byId[id];
      if (entry != null) notifier.addToCurrentPlaylist(entry);
    }
    return container.read(playlistServiceProvider).currentPlaylist.items.map((item) => item.uid).toList();
  }

  static String? currentUid(ProviderContainer container) =>
      container.read(playlistServiceProvider).currentPlaylist.currentItem?.uid;
}
