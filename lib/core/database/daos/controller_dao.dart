import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/controller_tables.dart';

part 'controller_dao.g.dart';

class WaveformWithKeyframes {
  final Waveform waveform;
  final List<WaveformKeyframe> keyframes;

  WaveformWithKeyframes({required this.waveform, required this.keyframes});
}

@DriftAccessor(
  tables: [
    Waveforms,
    WaveformKeyframes,
    FavoriteSlots,
    UsageLogs,
    WaveformConfigSyncStates,
    OfficialCatalogState,
  ],
)
class ControllerDao extends DatabaseAccessor<AppDatabase>
    with _$ControllerDaoMixin {
  ControllerDao(super.db);

  // --- 波形 ---

  Future<List<WaveformWithKeyframes>> getAllWaveforms() async {
    final waveformRows =
        await (select(waveforms)..orderBy([
          (t) => OrderingTerm.asc(t.channel),
          (t) => OrderingTerm.asc(t.id),
        ])).get();
    if (waveformRows.isEmpty) return const [];

    final ids = waveformRows.map((row) => row.id).toList();
    final keyframeRows =
        await (select(waveformKeyframes)
              ..where((t) => t.waveformId.isIn(ids))
              ..orderBy([
                (t) => OrderingTerm.asc(t.waveformId),
                (t) => OrderingTerm.asc(t.timeMs),
              ]))
            .get();

    final grouped = <int, List<WaveformKeyframe>>{};
    for (final row in keyframeRows) {
      grouped.putIfAbsent(row.waveformId, () => []).add(row);
    }

    return waveformRows
        .map(
          (waveform) => WaveformWithKeyframes(
            waveform: waveform,
            keyframes: grouped[waveform.id] ?? const [],
          ),
        )
        .toList();
  }

  Future<List<WaveformWithKeyframes>> getWaveformsByChannel(
    String channel,
  ) async {
    final channelWaveforms =
        await (select(waveforms)
              ..where((t) => t.channel.equals(channel))
              ..orderBy([(t) => OrderingTerm.asc(t.id)]))
            .get();

    if (channelWaveforms.isEmpty) return const [];

    final ids = channelWaveforms.map((w) => w.id).toList();
    final kfs =
        await (select(waveformKeyframes)
              ..where((t) => t.waveformId.isIn(ids))
              ..orderBy([
                (t) => OrderingTerm.asc(t.waveformId),
                (t) => OrderingTerm.asc(t.timeMs),
              ]))
            .get();

    final grouped = <int, List<WaveformKeyframe>>{};
    for (final kf in kfs) {
      grouped.putIfAbsent(kf.waveformId, () => []).add(kf);
    }

    return channelWaveforms
        .map(
          (w) => WaveformWithKeyframes(
            waveform: w,
            keyframes: grouped[w.id] ?? const [],
          ),
        )
        .toList();
  }

  Future<WaveformWithKeyframes?> getWaveformById(int id) async {
    final waveform =
        await (select(waveforms)
          ..where((t) => t.id.equals(id))).getSingleOrNull();
    if (waveform == null) return null;

    final keyframes =
        await (select(waveformKeyframes)
              ..where((t) => t.waveformId.equals(id))
              ..orderBy([(t) => OrderingTerm.asc(t.timeMs)]))
            .get();

    return WaveformWithKeyframes(waveform: waveform, keyframes: keyframes);
  }

  Future<WaveformWithKeyframes?> getWaveformByOfficialKey(
    String officialKey,
  ) async {
    final waveform =
        await (select(waveforms)
          ..where((t) => t.officialKey.equals(officialKey))).getSingleOrNull();
    if (waveform == null) return null;

    final keyframes =
        await (select(waveformKeyframes)
              ..where((t) => t.waveformId.equals(waveform.id))
              ..orderBy([(t) => OrderingTerm.asc(t.timeMs)]))
            .get();
    return WaveformWithKeyframes(waveform: waveform, keyframes: keyframes);
  }

  Future<WaveformWithKeyframes?> getWaveformByKey(String waveformKey) async {
    final waveform =
        await (select(waveforms)
          ..where((t) => t.waveformKey.equals(waveformKey))).getSingleOrNull();
    if (waveform == null) return null;
    final keyframes =
        await (select(waveformKeyframes)
              ..where((t) => t.waveformId.equals(waveform.id))
              ..orderBy([(t) => OrderingTerm.asc(t.timeMs)]))
            .get();
    return WaveformWithKeyframes(waveform: waveform, keyframes: keyframes);
  }

  Future<T> runInTransaction<T>(Future<T> Function() action) =>
      transaction(action);

  Future<int> insertWaveform(WaveformsCompanion waveform) =>
      into(waveforms).insert(waveform);

  Future<void> updateWaveform(WaveformsCompanion waveform) async {
    await update(
      waveforms,
    ).replace(waveform.copyWith(updatedAt: Value(DateTime.now())));
  }

  /// Repairs v8-era rows whose added v9 ownership fields contradict the
  /// legacy explicit custom marker. The caller already owns the transaction.
  Future<void> normalizeLegacyCustomWaveformInTransaction(int id) async {
    await (update(waveforms)..where((table) => table.id.equals(id))).write(
      WaveformsCompanion(
        kind: const Value('custom'),
        officialKey: const Value(null),
        contentRevision: const Value(null),
        isBuiltIn: const Value(false),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Collapses historical duplicate custom names before installing the
  /// database-level custom-name constraint. The newest row survives; every
  /// favorite-slot reference is redirected before obsolete rows are deleted.
  Future<void> deduplicateCustomWaveformsAndEnsureNameIndex() async {
    await transaction(() async {
      final rows = await getAllWaveforms();
      final groups = <(String, String), List<WaveformWithKeyframes>>{};
      for (final row in rows) {
        final waveform = row.waveform;
        if (waveform.kind != 'custom' || waveform.isBuiltIn) continue;
        groups
            .putIfAbsent((waveform.channel, waveform.name.trim()), () => [])
            .add(row);
      }
      for (final duplicates in groups.values.where((rows) => rows.length > 1)) {
        duplicates.sort((a, b) {
          final updated = b.waveform.updatedAt.compareTo(a.waveform.updatedAt);
          return updated != 0
              ? updated
              : b.waveform.id.compareTo(a.waveform.id);
        });
        final survivor = duplicates.first.waveform.id;
        for (final duplicate in duplicates.skip(1)) {
          await (update(favoriteSlots)..where(
            (slot) => slot.waveformId.equals(duplicate.waveform.id),
          )).write(FavoriteSlotsCompanion(waveformId: Value(survivor)));
          await deleteWaveformInTransaction(duplicate.waveform.id);
        }
      }
      await customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS '
        'waveforms_custom_channel_trimmed_name_unique '
        'ON waveforms(channel, trim(name)) '
        'WHERE kind = \'custom\' AND is_built_in = 0',
      );
    });
  }

  Future<void> deleteWaveform(int id) async {
    await transaction(() async {
      await deleteWaveformInTransaction(id);
    });
  }

  /// Low-level deletion primitive for callers that already own the
  /// surrounding transaction.
  Future<void> deleteWaveformInTransaction(int id) async {
    await deleteKeyframesForWaveform(id);
    await deleteFavoriteSlotsForWaveform(id);
    await (delete(waveforms)..where((t) => t.id.equals(id))).go();
  }

  /// Best-effort startup repair for obsolete remote presets. The caller may
  /// defer a failed repair without preventing the database from being used.
  Future<void> deleteObsoleteOfficialWaveforms() async {
    const obsoleteWaveformsWhere = """
      (channel = 'swing' AND name IN ('丝绒摩挲', '耳鬓厮磨'))
      OR (channel = 'vibration' AND name = '深海潜流')
    """;
    await transaction(() async {
      await customStatement(
        'DELETE FROM favorite_slots WHERE waveform_id IN '
        '(SELECT id FROM waveforms WHERE $obsoleteWaveformsWhere)',
      );
      await customStatement(
        'DELETE FROM waveform_keyframes WHERE waveform_id IN '
        '(SELECT id FROM waveforms WHERE $obsoleteWaveformsWhere)',
      );
      await customStatement(
        'DELETE FROM waveforms WHERE $obsoleteWaveformsWhere',
      );
    });
  }

  Future<void> insertKeyframes(
    List<WaveformKeyframesCompanion> keyframes,
  ) async {
    if (keyframes.isEmpty) return;

    await batch((b) {
      b.insertAll(waveformKeyframes, keyframes);
    });
  }

  Future<void> deleteKeyframesForWaveform(int waveformId) async =>
      (delete(waveformKeyframes)
        ..where((t) => t.waveformId.equals(waveformId))).go();

  // --- 常用槽位 ---

  Future<List<FavoriteSlot>> getAllFavoriteSlots() =>
      (select(favoriteSlots)..orderBy([
        (t) => OrderingTerm.asc(t.channel),
        (t) => OrderingTerm.asc(t.page),
        (t) => OrderingTerm.asc(t.slotIndex),
      ])).get();

  Future<List<FavoriteSlot>> getFavoriteSlotsByChannel(String channel) =>
      (select(favoriteSlots)
            ..where((t) => t.channel.equals(channel))
            ..orderBy([
              (t) => OrderingTerm.asc(t.page),
              (t) => OrderingTerm.asc(t.slotIndex),
            ]))
          .get();

  Future<void> upsertFavoriteSlot(FavoriteSlotsCompanion slot) async {
    await customStatement(
      'INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT(channel, page, slot_index) DO UPDATE SET '
      'waveform_id = excluded.waveform_id',
      [
        slot.channel.value,
        slot.page.value,
        slot.slotIndex.value,
        slot.waveformId.value,
      ],
    );
  }

  Future<void> deleteFavoriteSlot(
    String channel,
    int page,
    int slotIndex,
  ) async {
    await (delete(favoriteSlots)..where(
      (t) =>
          t.channel.equals(channel) &
          t.page.equals(page) &
          t.slotIndex.equals(slotIndex),
    )).go();
  }

  Future<void> deleteFavoriteSlotsForWaveform(int waveformId) async {
    await (delete(favoriteSlots)
      ..where((t) => t.waveformId.equals(waveformId))).go();
  }

  Future<void> updateSlotsOnPage(
    String channel,
    int page,
    List<FavoriteSlotsCompanion> slots,
  ) async {
    await transaction(() async {
      await updateSlotsOnPageInTransaction(channel, page, slots);
    });
  }

  /// Replaces one page's slots while the caller owns the transaction.
  Future<void> updateSlotsOnPageInTransaction(
    String channel,
    int page,
    List<FavoriteSlotsCompanion> slots,
  ) async {
    await (delete(favoriteSlots)
      ..where((t) => t.channel.equals(channel) & t.page.equals(page))).go();
    if (slots.isEmpty) return;
    await batch((b) {
      b.insertAll(favoriteSlots, slots);
    });
  }

  Future<void> replaceFavoriteSlotsForChannel(
    String channel,
    List<FavoriteSlotsCompanion> slots,
  ) async {
    await transaction(() async {
      await replaceFavoriteSlotsForChannelInTransaction(channel, slots);
    });
  }

  /// Low-level replacement primitive for callers that already own the
  /// surrounding transaction. Do not call this directly without one.
  Future<void> replaceFavoriteSlotsForChannelInTransaction(
    String channel,
    List<FavoriteSlotsCompanion> slots,
  ) async {
    await (delete(favoriteSlots)..where((t) => t.channel.equals(channel))).go();
    if (slots.isEmpty) return;
    await batch((b) {
      b.insertAll(favoriteSlots, slots);
    });
  }

  /// Clears only controller waveform configuration while the caller owns the
  /// surrounding transaction. Usage logs and all non-controller tables are
  /// intentionally left untouched.
  Future<void> clearWaveformConfigurationInTransaction() async {
    await delete(favoriteSlots).go();
    await delete(waveformKeyframes).go();
    await delete(waveforms).go();
    await delete(waveformConfigSyncStates).go();
    await delete(officialCatalogState).go();
  }

  Future<OfficialCatalogStateData?> getOfficialCatalogState() =>
      (select(officialCatalogState)
        ..where((state) => state.id.equals(1))).getSingleOrNull();

  Future<bool> hasOfficialWaveforms() async {
    final row =
        await (select(waveforms)
              ..where((waveform) => waveform.kind.equals('official'))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  Future<void> upsertOfficialCatalogState(
    OfficialCatalogStateCompanion state,
  ) => into(
    officialCatalogState,
  ).insertOnConflictUpdate(state.copyWith(id: const Value(1)));

  Future<WaveformConfigSyncState?> getWaveformConfigSyncState(String channel) =>
      (select(waveformConfigSyncStates)
        ..where((t) => t.channel.equals(channel))).getSingleOrNull();

  Future<void> upsertWaveformConfigSyncState(
    WaveformConfigSyncStatesCompanion state,
  ) => into(waveformConfigSyncStates).insertOnConflictUpdate(state);

  // --- 使用日志 ---

  Future<void> insertUsageLog(UsageLogsCompanion log) async =>
      into(usageLogs).insert(log);

  Future<List<UsageLog>> getUnsyncedLogs() =>
      (select(usageLogs)
            ..where((t) => t.isSynced.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.startTime)]))
          .get();

  Future<void> markLogsSynced(List<int> ids) async {
    if (ids.isEmpty) return;

    await (update(usageLogs)..where(
      (t) => t.id.isIn(ids),
    )).write(const UsageLogsCompanion(isSynced: Value(true)));
  }

  Future<void> deleteUsageLogs(List<int> ids) async {
    if (ids.isEmpty) return;

    await (delete(usageLogs)..where((t) => t.id.isIn(ids))).go();
  }
}
