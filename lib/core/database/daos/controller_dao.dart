import 'package:drift/drift.dart';

import '../../devices/models/configuration_scope.dart';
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
    ScopedOfficialCatalogStates,
  ],
)
class ControllerDao extends DatabaseAccessor<AppDatabase>
    with _$ControllerDaoMixin {
  ControllerDao(super.db, {String configurationScope = 'omao_one'})
    : _configurationScope =
          ConfigurationScope.parse(configurationScope).storageCode;

  ControllerDao.scoped(ControllerDao source, ConfigurationScope scope)
    : this(source.attachedDatabase, configurationScope: scope.storageCode);

  /// Creates a product-bound DAO without exposing the database's management
  /// accessor to business callers.
  ControllerDao.forScope(AppDatabase database, ConfigurationScope scope)
    : this(database, configurationScope: scope.storageCode);

  final String _configurationScope;

  // --- 波形 ---

  Future<List<WaveformWithKeyframes>> getAllWaveforms() async {
    final waveformRows =
        await (select(waveforms)
              ..where(
                (row) => row.configurationScope.equals(_configurationScope),
              )
              ..orderBy([
                (t) => OrderingTerm.asc(t.channel),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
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
              ..where(
                (t) =>
                    t.configurationScope.equals(_configurationScope) &
                    t.channel.equals(channel),
              )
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
        await (select(waveforms)..where(
          (t) =>
              t.id.equals(id) &
              t.configurationScope.equals(_configurationScope),
        )).getSingleOrNull();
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
        await (select(waveforms)..where(
          (t) =>
              t.officialKey.equals(officialKey) &
              t.configurationScope.equals(_configurationScope),
        )).getSingleOrNull();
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
        await (select(waveforms)..where(
          (t) =>
              t.waveformKey.equals(waveformKey) &
              t.configurationScope.equals(_configurationScope),
        )).getSingleOrNull();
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

  Future<int> insertWaveform(WaveformsCompanion waveform) => into(
    waveforms,
  ).insert(waveform.copyWith(configurationScope: Value(_configurationScope)));

  Future<void> updateWaveform(WaveformsCompanion waveform) async {
    final id = waveform.id.value;
    await (update(waveforms)..where(
      (row) =>
          row.id.equals(id) &
          row.configurationScope.equals(_configurationScope),
    )).write(
      waveform.copyWith(
        configurationScope: Value(_configurationScope),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Repairs v8-era rows whose added v9 ownership fields contradict the
  /// legacy explicit custom marker. The caller already owns the transaction.
  Future<void> normalizeLegacyCustomWaveformInTransaction(int id) async {
    await (update(waveforms)..where(
      (table) =>
          table.id.equals(id) &
          table.configurationScope.equals(_configurationScope),
    )).write(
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
    await transaction(
      deduplicateCustomWaveformsAndEnsureNameIndexInTransaction,
    );
  }

  /// Transaction-owned variant used when a caller must repair historical
  /// custom duplicates before performing further dependent writes.
  Future<void>
  deduplicateCustomWaveformsAndEnsureNameIndexInTransaction() async {
    final rows = await getAllWaveforms();
    final groups = <(String, String, String), List<WaveformWithKeyframes>>{};
    for (final row in rows) {
      final waveform = row.waveform;
      // Runtime ownership is determined by `kind`. The legacy
      // `is_built_in` column remains protected by the row-level identity
      // CHECK, but must not influence normal business decisions.
      if (waveform.kind != 'custom') continue;
      groups
          .putIfAbsent((
            waveform.configurationScope,
            waveform.channel,
            waveform.name.trim(),
          ), () => [])
          .add(row);
    }
    for (final duplicates in groups.values.where((rows) => rows.length > 1)) {
      duplicates.sort((a, b) {
        final updated = b.waveform.updatedAt.compareTo(a.waveform.updatedAt);
        return updated != 0 ? updated : b.waveform.id.compareTo(a.waveform.id);
      });
      final survivor = duplicates.first.waveform.id;
      for (final duplicate in duplicates.skip(1)) {
        await (update(favoriteSlots)..where(
          (slot) =>
              slot.waveformId.equals(duplicate.waveform.id) &
              slot.configurationScope.equals(_configurationScope),
        )).write(FavoriteSlotsCompanion(waveformId: Value(survivor)));
        await deleteWaveformInTransaction(duplicate.waveform.id);
      }
    }
    // The old index predates product-scoped configuration. It must be
    // removed explicitly because CREATE INDEX IF NOT EXISTS cannot replace
    // an existing index with a different key.
    await customStatement(
      'DROP INDEX IF EXISTS waveforms_custom_channel_trimmed_name_unique',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS '
      'waveforms_custom_scope_channel_trimmed_name_unique '
      'ON waveforms(configuration_scope, channel, trim(name)) '
      "WHERE kind = 'custom'",
    );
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
    await (delete(waveforms)..where(
      (t) => t.id.equals(id) & t.configurationScope.equals(_configurationScope),
    )).go();
  }

  /// Deletes only waveform-table rows. Favorite-slot references are
  /// intentionally left untouched so a cross-table coordinator must resolve
  /// them before this operation can succeed.
  Future<void> deleteWaveformTablesInTransaction(int id) async {
    await deleteKeyframesForWaveform(id);
    await (delete(waveforms)..where(
      (t) => t.id.equals(id) & t.configurationScope.equals(_configurationScope),
    )).go();
  }

  Future<void> insertKeyframes(
    List<WaveformKeyframesCompanion> keyframes,
  ) async {
    if (keyframes.isEmpty) return;

    await _assertWaveformIdsInScope(
      keyframes.map((keyframe) => keyframe.waveformId.value),
    );

    await batch((b) {
      b.insertAll(waveformKeyframes, keyframes);
    });
  }

  Future<void> deleteKeyframesForWaveform(int waveformId) async {
    await _assertWaveformIdsInScope([waveformId]);
    await (delete(waveformKeyframes)
      ..where((t) => t.waveformId.equals(waveformId))).go();
  }

  Future<void> _assertWaveformIdsInScope(Iterable<int> ids) async {
    final waveformIds = ids.where((id) => id > 0).toSet();
    if (waveformIds.isEmpty) return;
    final scopedIds =
        await (select(waveforms)..where(
          (waveform) =>
              waveform.id.isIn(waveformIds) &
              waveform.configurationScope.equals(_configurationScope),
        )).map((row) => row.id).get();
    if (scopedIds.length != waveformIds.length) {
      throw Exception(
        'Waveform does not belong to the active configuration scope',
      );
    }
  }

  // --- 常用槽位 ---

  Future<List<FavoriteSlot>> getAllFavoriteSlots() =>
      (select(favoriteSlots)
            ..where(
              (slot) => slot.configurationScope.equals(_configurationScope),
            )
            ..orderBy([
              (t) => OrderingTerm.asc(t.channel),
              (t) => OrderingTerm.asc(t.page),
              (t) => OrderingTerm.asc(t.slotIndex),
            ]))
          .get();

  Future<List<FavoriteSlot>> getFavoriteSlotsByChannel(String channel) =>
      (select(favoriteSlots)
            ..where(
              (t) =>
                  t.configurationScope.equals(_configurationScope) &
                  t.channel.equals(channel),
            )
            ..orderBy([
              (t) => OrderingTerm.asc(t.page),
              (t) => OrderingTerm.asc(t.slotIndex),
            ]))
          .get();

  Future<void> upsertFavoriteSlot(FavoriteSlotsCompanion slot) async {
    await customStatement(
      'INSERT INTO favorite_slots '
      '(configuration_scope, channel, page, slot_index, waveform_id) '
      'VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT(configuration_scope, channel, page, slot_index) DO UPDATE SET '
      'waveform_id = excluded.waveform_id',
      [
        _configurationScope,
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
          t.configurationScope.equals(_configurationScope) &
          t.channel.equals(channel) &
          t.page.equals(page) &
          t.slotIndex.equals(slotIndex),
    )).go();
  }

  Future<void> deleteFavoriteSlotsForWaveform(int waveformId) async {
    await (delete(favoriteSlots)..where(
      (t) =>
          t.waveformId.equals(waveformId) &
          t.configurationScope.equals(_configurationScope),
    )).go();
  }

  /// Deletes persisted slots selected by their primary IDs while the caller
  /// owns the surrounding transaction. This is used for rows whose channel is
  /// no longer safe to decode, so deleting by `(channel, page, slotIndex)`
  /// would be unsafe.
  Future<void> deleteFavoriteSlotsByIdsInTransaction(Iterable<int> ids) async {
    final validIds = ids.where((id) => id > 0).toSet();
    if (validIds.isEmpty) return;
    await (delete(favoriteSlots)..where(
      (slot) =>
          slot.id.isIn(validIds) &
          slot.configurationScope.equals(_configurationScope),
    )).go();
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
    await (delete(favoriteSlots)..where(
      (t) =>
          t.configurationScope.equals(_configurationScope) &
          t.channel.equals(channel) &
          t.page.equals(page),
    )).go();
    if (slots.isEmpty) return;
    await batch((b) {
      b.insertAll(
        favoriteSlots,
        slots.map(
          (slot) =>
              slot.copyWith(configurationScope: Value(_configurationScope)),
        ),
      );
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
    await (delete(favoriteSlots)..where(
      (t) =>
          t.configurationScope.equals(_configurationScope) &
          t.channel.equals(channel),
    )).go();
    if (slots.isEmpty) return;
    await batch((b) {
      b.insertAll(
        favoriteSlots,
        slots.map(
          (slot) =>
              slot.copyWith(configurationScope: Value(_configurationScope)),
        ),
      );
    });
  }

  /// Clears only controller waveform configuration while the caller owns the
  /// surrounding transaction. Usage logs and all non-controller tables are
  /// intentionally left untouched.
  Future<void> clearWaveformConfigurationInTransaction() async {
    final waveformIds =
        (await (select(waveforms)..where(
              (row) => row.configurationScope.equals(_configurationScope),
            )).get())
            .map((row) => row.id)
            .toList();
    await (delete(
      favoriteSlots,
    )..where((row) => row.configurationScope.equals(_configurationScope))).go();
    if (waveformIds.isNotEmpty) {
      await (delete(waveformKeyframes)
        ..where((row) => row.waveformId.isIn(waveformIds))).go();
    }
    await (delete(
      waveforms,
    )..where((row) => row.configurationScope.equals(_configurationScope))).go();
    await (delete(
      waveformConfigSyncStates,
    )..where((row) => row.configurationScope.equals(_configurationScope))).go();
    await (delete(
      officialCatalogState,
    )..where((row) => row.configurationScope.equals(_configurationScope))).go();
    await (delete(scopedOfficialCatalogStates)..where(
      (state) => state.configurationScope.equals(_configurationScope),
    )).go();
  }

  Future<OfficialCatalogStateData?> getOfficialCatalogState() =>
      (select(officialCatalogState)..where(
        (state) => state.configurationScope.equals(_configurationScope),
      )).getSingleOrNull();

  /// Reads catalog identity for an explicitly selected scope. This is a
  /// catalog-management API, not a normal product configuration read.
  Future<ScopedOfficialCatalogState?> getScopedOfficialCatalogState(
    ConfigurationScope scope,
  ) =>
      (select(scopedOfficialCatalogStates)..where(
        (state) => state.configurationScope.equals(scope.storageCode),
      )).getSingleOrNull();

  Future<void> upsertScopedOfficialCatalogState(
    ScopedOfficialCatalogStatesCompanion state,
  ) => into(scopedOfficialCatalogStates).insertOnConflictUpdate(state);

  Future<bool> hasOfficialWaveforms() async {
    final row =
        await (select(waveforms)
              ..where(
                (waveform) =>
                    waveform.configurationScope.equals(_configurationScope) &
                    waveform.kind.equals('official'),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  Future<void> upsertOfficialCatalogState(
    OfficialCatalogStateCompanion state,
  ) => transaction(() async {
    await into(officialCatalogState).insertOnConflictUpdate(
      state.copyWith(
        id: const Value(1),
        configurationScope: Value(_configurationScope),
      ),
    );
    final current = await getOfficialCatalogState();
    final source = current?.source;
    final revision = current?.catalogRevision;
    final hash = current?.catalogHash;
    if (source == null ||
        source.trim().isEmpty ||
        revision == null ||
        revision <= 0 ||
        hash == null ||
        hash.trim().isEmpty) {
      await (delete(scopedOfficialCatalogStates)..where(
        (row) => row.configurationScope.equals(_configurationScope),
      )).go();
      return;
    }
    await upsertScopedOfficialCatalogState(
      ScopedOfficialCatalogStatesCompanion.insert(
        configurationScope: _configurationScope,
        source: source,
        catalogRevision: revision,
        catalogHash: hash,
        hashScheme: 'legacy-v1',
      ),
    );
  });

  Future<WaveformConfigSyncState?> getWaveformConfigSyncState(String channel) =>
      (select(waveformConfigSyncStates)..where(
        (t) =>
            t.configurationScope.equals(_configurationScope) &
            t.channel.equals(channel),
      )).getSingleOrNull();

  Future<void> upsertWaveformConfigSyncState(
    WaveformConfigSyncStatesCompanion state,
  ) => into(waveformConfigSyncStates).insertOnConflictUpdate(
    state.copyWith(configurationScope: Value(_configurationScope)),
  );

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
