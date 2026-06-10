import 'package:drift/drift.dart';
import '../app_database.dart';
import '../tables/resonance_tables.dart';

part 'resonance_dao.g.dart';

@DriftAccessor(
  tables: [
    AudioEntries,
    AudioCollections,
    EntryCollectionCrossRef,
    Playlists,
    PlaylistItems,
    Subtitles,
    SignalFiles,
    ScriptFiles,
  ],
)
class ResonanceDao extends DatabaseAccessor<AppDatabase>
    with _$ResonanceDaoMixin {
  ResonanceDao(super.db);

  // ── AudioEntries ──────────────────────────────────────────────────────

  Future<List<AudioEntry>> getAllEntries() => select(audioEntries).get();

  Stream<List<AudioEntry>> watchAllEntries() => select(audioEntries).watch();

  Future<AudioEntry?> getEntry(int id) =>
      (select(audioEntries)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<List<AudioEntry>> getEntriesByIds(List<int> ids) {
    if (ids.isEmpty) return Future.value(const []);
    return (select(audioEntries)..where((t) => t.id.isIn(ids))).get();
  }

  Future<int> insertEntry(AudioEntriesCompanion entry) =>
      into(audioEntries).insert(entry);

  Future<void> insertEntries(List<AudioEntriesCompanion> entries) async {
    await batch((b) => b.insertAll(audioEntries, entries));
  }

  Future<bool> updateEntry(AudioEntriesCompanion entry) =>
      update(audioEntries).replace(entry);

  Future<int> deleteEntry(int id) =>
      (delete(audioEntries)..where((t) => t.id.equals(id))).go();

  Future<void> deleteEntries(List<int> ids) async {
    await (delete(audioEntries)..where((t) => t.id.isIn(ids))).go();
  }

  // ── AudioCollections ──────────────────────────────────────────────────

  Future<List<AudioCollection>> getAllCollections() =>
      select(audioCollections).get();

  /// Returns collections with entry counts as a map.
  Future<Map<int, int>> getCollectionEntryCounts() async {
    final query = select(audioCollections).join([
      leftOuterJoin(
        entryCollectionCrossRef,
        entryCollectionCrossRef.collectionId.equalsExp(audioCollections.id),
      ),
    ]);

    final rows = await query.get();
    final counts = <int, int>{};
    for (final row in rows) {
      final collection = row.readTable(audioCollections);
      final crossRef = row.readTableOrNull(entryCollectionCrossRef);
      counts[collection.id] =
          (counts[collection.id] ?? 0) + (crossRef != null ? 1 : 0);
    }
    return counts;
  }

  /// Returns total duration (ms) per collection from joined entries.
  Future<Map<int, int>> getCollectionTotalDurations() async {
    final query = select(entryCollectionCrossRef).join([
      innerJoin(
        audioEntries,
        audioEntries.id.equalsExp(entryCollectionCrossRef.entryId),
      ),
    ]);
    final rows = await query.get();
    final durations = <int, int>{};
    for (final row in rows) {
      final cid = row.readTable(entryCollectionCrossRef).collectionId;
      final entry = row.readTable(audioEntries);
      durations[cid] = (durations[cid] ?? 0) + entry.durationMs;
    }
    return durations;
  }

  Stream<List<AudioCollection>> watchAllCollections() =>
      select(audioCollections).watch();

  Future<AudioCollection?> getCollection(int id) =>
      (select(audioCollections)
        ..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<int> insertCollection(AudioCollectionsCompanion collection) =>
      into(audioCollections).insert(collection);

  Future<bool> updateCollection(AudioCollectionsCompanion collection) =>
      update(audioCollections).replace(collection);

  Future<int> deleteCollection(int id) async {
    // Delete cross-refs first to avoid foreign key constraint
    await (delete(entryCollectionCrossRef)
      ..where((t) => t.collectionId.equals(id))).go();
    return (delete(audioCollections)..where((t) => t.id.equals(id))).go();
  }

  // ── EntryCollectionCrossRef ───────────────────────────────────────────

  Future<void> addEntryToCollection(int entryId, int collectionId) async {
    final maxOrder = await _maxSortOrder(collectionId);
    await into(entryCollectionCrossRef).insert(
      EntryCollectionCrossRefCompanion.insert(
        entryId: entryId,
        collectionId: collectionId,
        sortOrder: Value(maxOrder + 1),
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<void> addEntriesToCollection(
    List<int> entryIds,
    int collectionId,
  ) async {
    final maxOrder = await _maxSortOrder(collectionId);
    await batch((b) {
      for (var i = 0; i < entryIds.length; i++) {
        b.insert(
          entryCollectionCrossRef,
          EntryCollectionCrossRefCompanion.insert(
            entryId: entryIds[i],
            collectionId: collectionId,
            sortOrder: Value(maxOrder + i + 1),
          ),
          mode: InsertMode.insertOrIgnore,
        );
      }
    });
  }

  Future<int> removeEntryFromCollection(int entryId, int collectionId) =>
      (delete(entryCollectionCrossRef)..where(
        (t) => t.entryId.equals(entryId) & t.collectionId.equals(collectionId),
      )).go();

  Future<List<AudioEntry>> getEntriesForCollection(int collectionId) async {
    final query =
        select(audioEntries).join([
            innerJoin(
              entryCollectionCrossRef,
              entryCollectionCrossRef.entryId.equalsExp(audioEntries.id),
            ),
          ])
          ..where(entryCollectionCrossRef.collectionId.equals(collectionId))
          ..orderBy([OrderingTerm.asc(entryCollectionCrossRef.sortOrder)]);

    final rows = await query.get();
    return rows.map((row) => row.readTable(audioEntries)).toList();
  }

  Stream<List<AudioEntry>> watchEntriesForCollection(int collectionId) {
    final query =
        select(audioEntries).join([
            innerJoin(
              entryCollectionCrossRef,
              entryCollectionCrossRef.entryId.equalsExp(audioEntries.id),
            ),
          ])
          ..where(entryCollectionCrossRef.collectionId.equals(collectionId))
          ..orderBy([OrderingTerm.asc(entryCollectionCrossRef.sortOrder)]);

    return query.watch().map(
      (rows) => rows.map((row) => row.readTable(audioEntries)).toList(),
    );
  }

  Future<void> reorderEntriesInCollection(
    int collectionId,
    List<int> entryIds,
  ) async {
    await batch((b) {
      for (var i = 0; i < entryIds.length; i++) {
        b.update(
          entryCollectionCrossRef,
          EntryCollectionCrossRefCompanion(sortOrder: Value(i)),
          where:
              ($EntryCollectionCrossRefTable t) =>
                  t.entryId.equals(entryIds[i]) &
                  t.collectionId.equals(collectionId),
        );
      }
    });
  }

  Future<int> _maxSortOrder(int collectionId) async {
    final query =
        selectOnly(entryCollectionCrossRef)
          ..addColumns([entryCollectionCrossRef.sortOrder.max()])
          ..where(entryCollectionCrossRef.collectionId.equals(collectionId));
    final result = await query.getSingleOrNull();
    return result?.read(entryCollectionCrossRef.sortOrder.max()) ?? -1;
  }

  // ── Cleanup ──────────────────────────────────────────────────────────

  /// Remove all cross-refs linking an entry to any collection.
  Future<int> deleteEntryFromAllCollections(int entryId) =>
      (delete(entryCollectionCrossRef)
        ..where((t) => t.entryId.equals(entryId))).go();

  Future<int> deleteEntriesFromAllCollections(List<int> entryIds) {
    if (entryIds.isEmpty) return Future.value(0);
    return (delete(entryCollectionCrossRef)
      ..where((t) => t.entryId.isIn(entryIds))).go();
  }

  /// Remove all playlist item records for an entry.
  Future<int> deletePlaylistItemsForEntry(int entryId) =>
      (delete(playlistItems)..where((t) => t.entryId.equals(entryId))).go();

  Future<int> deletePlaylistItemsForEntries(List<int> entryIds) {
    if (entryIds.isEmpty) return Future.value(0);
    return (delete(playlistItems)..where((t) => t.entryId.isIn(entryIds))).go();
  }

  // ── Collection titles ───────────────────────────────────────────────

  Future<List<String>> getAllCollectionTitles() async {
    final rows = await select(audioCollections).get();
    return rows.map((r) => r.title).toList();
  }

  /// Get collection IDs that contain a given entry.
  Future<Set<int>> getCollectionIdsForEntry(int entryId) async {
    final rows =
        await (select(entryCollectionCrossRef)
          ..where((t) => t.entryId.equals(entryId))).get();
    return rows.map((r) => r.collectionId).toSet();
  }

  /// Get collection IDs that contain any of the given entries.
  Future<Set<int>> getCollectionIdsForEntries(List<int> entryIds) async {
    if (entryIds.isEmpty) return {};
    final rows =
        await (select(entryCollectionCrossRef)
          ..where((t) => t.entryId.isIn(entryIds))).get();
    return rows.map((r) => r.collectionId).toSet();
  }

  // ── Subtitles ─────────────────────────────────────────────────────────

  Future<List<Subtitle>> getAllSubtitles() => select(subtitles).get();

  Future<List<Subtitle>> getSubtitlesForEntry(int entryId) =>
      (select(subtitles)..where((t) => t.entryId.equals(entryId))).get();

  Future<List<Subtitle>> getSubtitlesForEntries(List<int> entryIds) {
    if (entryIds.isEmpty) return Future.value(const []);
    return (select(subtitles)..where((t) => t.entryId.isIn(entryIds))).get();
  }

  Future<int> insertSubtitle(SubtitlesCompanion subtitle) =>
      into(subtitles).insert(subtitle);

  Future<void> updateSubtitlePath(int id, String filePath) async {
    await (update(subtitles)..where((t) => t.id.equals(id))).write(
      SubtitlesCompanion(filePath: Value(filePath)),
    );
  }

  Future<int> deleteSubtitlesForEntry(int entryId) =>
      (delete(subtitles)..where((t) => t.entryId.equals(entryId))).go();

  Future<int> deleteSubtitlesForEntryLanguage(int entryId, String language) =>
      (delete(subtitles)..where(
        (t) => t.entryId.equals(entryId) & t.language.equals(language),
      )).go();

  // ── SignalFiles ───────────────────────────────────────────────────────

  Future<List<SignalFile>> getAllSignalFiles() => select(signalFiles).get();

  Future<SignalFile?> getSignalFileForEntry(int entryId) async {
    final rows = await (select(signalFiles)
          ..where((t) => t.entryId.equals(entryId))
          ..limit(1))
        .get();
    return rows.firstOrNull;
  }

  Future<List<SignalFile>> getSignalFilesForEntries(List<int> entryIds) {
    if (entryIds.isEmpty) return Future.value(const []);
    return (select(signalFiles)..where((t) => t.entryId.isIn(entryIds))).get();
  }

  Future<void> updateSignalFilePath(int id, String filePath) async {
    await (update(signalFiles)..where((t) => t.id.equals(id))).write(
      SignalFilesCompanion(filePath: Value(filePath)),
    );
  }

  Future<int> insertSignalFile(SignalFilesCompanion signalFile) async {
    // 先删除旧记录，防止同一 entryId 产生多条
    final entryId = signalFile.entryId.value;
    await deleteSignalFilesForEntry(entryId);
    return into(signalFiles).insert(signalFile);
  }

  Future<int> deleteSignalFilesForEntry(int entryId) =>
      (delete(signalFiles)..where((t) => t.entryId.equals(entryId))).go();

  // ── ScriptFiles ───────────────────────────────────────────────────────

  Future<List<ScriptFile>> getAllScriptFiles() => select(scriptFiles).get();

  Future<ScriptFile?> getScriptFileForEntry(int entryId) =>
      (select(scriptFiles)
        ..where((t) => t.entryId.equals(entryId))).getSingleOrNull();

  Future<List<ScriptFile>> getScriptFilesForEntries(List<int> entryIds) {
    if (entryIds.isEmpty) return Future.value(const []);
    return (select(scriptFiles)..where((t) => t.entryId.isIn(entryIds))).get();
  }

  Future<int> insertScriptFile(ScriptFilesCompanion scriptFile) =>
      into(scriptFiles).insert(scriptFile);

  Future<void> updateScriptFilePath(int id, String filePath) async {
    await (update(scriptFiles)..where((t) => t.id.equals(id))).write(
      ScriptFilesCompanion(filePath: Value(filePath)),
    );
  }

  Future<int> deleteScriptFilesForEntry(int entryId) =>
      (delete(scriptFiles)..where((t) => t.entryId.equals(entryId))).go();

  Future<int> deleteSubtitlesForEntries(List<int> entryIds) {
    if (entryIds.isEmpty) return Future.value(0);
    return (delete(subtitles)..where((t) => t.entryId.isIn(entryIds))).go();
  }

  Future<int> deleteSignalFilesForEntries(List<int> entryIds) {
    if (entryIds.isEmpty) return Future.value(0);
    return (delete(signalFiles)..where((t) => t.entryId.isIn(entryIds))).go();
  }

  Future<int> deleteScriptFilesForEntries(List<int> entryIds) {
    if (entryIds.isEmpty) return Future.value(0);
    return (delete(scriptFiles)..where((t) => t.entryId.isIn(entryIds))).go();
  }

  Future<void> deleteEntriesCompletely(List<int> entryIds) async {
    if (entryIds.isEmpty) return;
    await transaction(() async {
      await deleteSubtitlesForEntries(entryIds);
      await deleteSignalFilesForEntries(entryIds);
      await deleteScriptFilesForEntries(entryIds);
      await deleteEntriesFromAllCollections(entryIds);
      await deletePlaylistItemsForEntries(entryIds);
      await deleteEntries(entryIds);
    });
  }
}
