import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart' as db;
import '../../../core/database/app_database.dart'
    hide Waveform, WaveformKeyframe, DeviceBinding, FavoriteSlot, UsageLog;
import '../../../core/database/daos/controller_dao.dart';
import '../../../core/database/daos/user_dao.dart';
import '../../../core/storage/user_database_write_coordinator.dart';
import '../domain/models/device_binding.dart';
import '../domain/models/favorite_slot.dart';
import '../domain/models/official_waveform_change.dart';
import '../domain/models/usage_log.dart';
import '../domain/models/waveform.dart';
import '../domain/models/waveform_config_snapshot.dart';
import '../domain/services/waveform_strength_policy.dart';
import 'bundled_official_waveform_catalog.dart';
import 'controller_debug_waveform_presets.dart';
import 'controller_waveform_config_codec.dart';
import '../domain/repositories/controller_repository.dart';

/// A known historical-data conflict in the bundled official catalog.
///
/// Callers may safely keep rendering already-readable local configuration for
/// this error. Database I/O, schema and other unexpected write failures must
/// not be converted to this type.
class OfficialCatalogDataConflictException extends StateError {
  OfficialCatalogDataConflictException(super.message);
}

class ControllerRepositoryImpl implements ControllerRepository {
  final ControllerDao _dao;
  final UserDao _userDao;
  final UserDatabaseWriteCoordinator? _writeCoordinator;
  Future<void>? _initializeOfficialCatalogFuture;

  ControllerRepositoryImpl(
    this._dao,
    this._userDao, {
    UserDatabaseWriteCoordinator? writeCoordinator,
  }) : _writeCoordinator = writeCoordinator;

  Future<T> _runWrite<T>(String operation, Future<T> Function() action) =>
      _writeCoordinator?.run(operation, action) ?? action();

  FavoriteSlot _mapFavoriteSlot(db.FavoriteSlot row) {
    return FavoriteSlot(
      channel: WaveformChannel.values.byName(row.channel),
      page: row.page,
      index: row.slotIndex,
      waveformId: row.waveformId,
    );
  }

  FavoriteSlot? _mapFavoriteSlotIfValid(db.FavoriteSlot row) {
    if (!_isKnownChannel(row.channel)) return null;
    return _mapFavoriteSlot(row);
  }

  @override
  Future<void> initializeOfficialCatalog() {
    final inFlight = _initializeOfficialCatalogFuture;
    if (inFlight != null) return inFlight;

    final future = _runWrite(
      'controller.catalog.initialize',
      _initializeOfficialCatalogInternal,
    );
    late final Future<void> trackedFuture;
    trackedFuture = future.whenComplete(() {
      if (identical(_initializeOfficialCatalogFuture, trackedFuture)) {
        _initializeOfficialCatalogFuture = null;
      }
    });
    _initializeOfficialCatalogFuture = trackedFuture;
    return trackedFuture;
  }

  @override
  Future<void> resetWaveformConfigurationToOfficialDefaults() => _runWrite(
    'controller.config.reset-to-official-defaults',
    () => _dao.runInTransaction(() async {
      await _dao.clearWaveformConfigurationInTransaction();
      final bundled = BundledOfficialWaveformCatalog.buildAll();
      for (final waveform in bundled) {
        await _saveWaveformUncheckedInTransaction(waveform);
      }
      final waveforms = _mapValidWaveforms(await _dao.getAllWaveforms());
      for (final channel in WaveformChannel.values) {
        await _ensureDefaultFavoriteSlots(
          channel: channel,
          waveforms: waveforms,
          existingSlots: const [],
          orderedNames: BundledOfficialWaveformCatalog.buildForChannel(
            channel,
          ).map((waveform) => waveform.name).toList(growable: false),
        );
      }
    }),
  );

  Future<void> _initializeOfficialCatalogInternal() async {
    final bundled = BundledOfficialWaveformCatalog.buildAll();
    final bundledByKey = {
      for (final waveform in bundled) waveform.officialKey!: waveform,
    };
    await _rebuildOfficialCatalogIfNeeded(bundled, bundledByKey);
    final existing = _mapValidWaveforms(await _dao.getAllWaveforms());
    final keyedOfficial = {
      for (final waveform in existing)
        if (waveform.effectiveKind == WaveformKind.official &&
            waveform.officialKey != null)
          waveform.officialKey!: waveform,
    };

    final legacyBackfills = <Waveform>[];
    for (final official in bundled) {
      if (keyedOfficial.containsKey(official.officialKey)) continue;
      final legacy = existing.where(
        (waveform) =>
            waveform.isBuiltIn &&
            waveform.officialKey == null &&
            waveform.channel == official.channel &&
            waveform.name == official.name,
      );
      if (legacy.isEmpty) continue;
      final waveform = legacy.first;
      // Older rows only had isBuiltIn + name/channel as their identity. Once
      // that combination uniquely matches bundled content, upgrade it
      // in-place so favorite-slot references retain the same waveform id.
      final backfill = official.copyWith(id: waveform.id);
      legacyBackfills.add(backfill);
      keyedOfficial[official.officialKey!] = backfill;
    }

    final upgrades = [
      for (final official in bundled)
        if (keyedOfficial[official.officialKey] == null ||
            (keyedOfficial[official.officialKey]!.contentRevision ?? 0) <
                (official.contentRevision ?? 0))
          OfficialWaveformChange.upsert(official),
    ];
    await _dao.runInTransaction(() async {
      for (final backfill in legacyBackfills) {
        await _saveWaveformUncheckedInTransaction(backfill);
      }
      await _applyOfficialCatalogChangesInTransaction(upgrades);

      final allWaveforms = _mapValidWaveforms(await _dao.getAllWaveforms());
      final allSlots = await _dao.getAllFavoriteSlots();
      await _ensureDefaultFavoriteSlots(
        channel: WaveformChannel.swing,
        waveforms: allWaveforms,
        existingSlots: allSlots,
        orderedNames: BundledOfficialWaveformCatalog.buildForChannel(
          WaveformChannel.swing,
        ).map((waveform) => waveform.name).toList(growable: false),
      );
      await _ensureDefaultFavoriteSlots(
        channel: WaveformChannel.vibration,
        waveforms: allWaveforms,
        existingSlots: allSlots,
        orderedNames: BundledOfficialWaveformCatalog.buildForChannel(
          WaveformChannel.vibration,
        ).map((waveform) => waveform.name).toList(growable: false),
      );
    });
    await _dao.deduplicateCustomWaveformsAndEnsureNameIndex();
  }

  /// Rebuilds the complete official subset when it no longer exactly matches
  /// bundled content. Custom waveforms survive; restorable slots are compacted
  /// only within their original page.
  Future<void> _rebuildOfficialCatalogIfNeeded(
    List<Waveform> bundled,
    Map<String, Waveform> bundledByKey,
  ) async {
    final rows = await _dao.getAllWaveforms();
    final bundledByLegacyIdentity = <(WaveformChannel, String), Waveform>{};
    final ambiguousLegacyIdentities = <(WaveformChannel, String)>{};
    for (final waveform in bundled) {
      final identity = (waveform.channel, waveform.name);
      if (bundledByLegacyIdentity.containsKey(identity)) {
        ambiguousLegacyIdentities.add(identity);
      } else {
        bundledByLegacyIdentity[identity] = waveform;
      }
    }
    if (!_requiresOfficialCatalogRebuild(
      rows,
      bundledByKey,
      bundledByLegacyIdentity,
      ambiguousLegacyIdentities,
    )) {
      return;
    }

    final slots = await _dao.getAllFavoriteSlots();
    final rowsById = {for (final row in rows) row.waveform.id: row};
    final restorableByChannel =
        <
          WaveformChannel,
          List<
            (int page, int index, int order, int? customId, String? officialKey)
          >
        >{};
    final channelsWithHistoricalSlots = <WaveformChannel>{};
    for (final slot in slots) {
      final sourceChannel = _parseChannel(slot.channel);
      if (sourceChannel == null ||
          slot.page < 0 ||
          slot.page >= ControllerWaveformConfigCodec.totalPages ||
          slot.slotIndex < 0 ||
          slot.slotIndex >= ControllerWaveformConfigCodec.slotsPerPage) {
        continue;
      }
      channelsWithHistoricalSlots.add(sourceChannel);
      final row = rowsById[slot.waveformId];
      if (row == null) continue;
      final bundledWaveform = _bundledOfficialForRow(
        row,
        bundledByKey,
        bundledByLegacyIdentity,
        ambiguousLegacyIdentities,
      );
      if (bundledWaveform != null) {
        restorableByChannel.putIfAbsent(bundledWaveform.channel, () => []).add((
          slot.page,
          slot.slotIndex,
          slot.id,
          null,
          bundledWaveform.officialKey,
        ));
        continue;
      }
      final waveform = _toWaveformDomainIfValid(row);
      if (row.waveform.isBuiltIn) {
        // An identifiable historical official row without a current bundled
        // counterpart is intentionally not restored. Its page is compacted
        // from later restorable slots below.
        continue;
      }
      if (waveform != null) {
        restorableByChannel.putIfAbsent(waveform.channel, () => []).add((
          slot.page,
          slot.slotIndex,
          slot.id,
          waveform.id,
          null,
        ));
      }
    }

    await _dao.runInTransaction(() async {
      for (final row in rows) {
        final bundledWaveform = _bundledOfficialForRow(
          row,
          bundledByKey,
          bundledByLegacyIdentity,
          ambiguousLegacyIdentities,
        );
        if (bundledWaveform != null || row.waveform.isBuiltIn) {
          await _dao.deleteWaveformInTransaction(row.waveform.id);
        } else if (_needsLegacyCustomNormalization(row)) {
          await _dao.normalizeLegacyCustomWaveformInTransaction(
            row.waveform.id,
          );
        }
      }

      final rebuiltIdsByKey = <String, int>{};
      for (final waveform in bundled) {
        final id = await _saveWaveformUncheckedInTransaction(waveform);
        rebuiltIdsByKey[waveform.officialKey!] = id;
      }

      for (final channel in WaveformChannel.values) {
        final List<
          (int page, int index, int order, int? customId, String? officialKey)
        >
        candidates =
            restorableByChannel[channel] ??
            const <
              (
                int page,
                int index,
                int order,
                int? customId,
                String? officialKey,
              )
            >[];
        final replacements = <FavoriteSlotsCompanion>[];
        for (
          var page = 0;
          page < ControllerWaveformConfigCodec.totalPages;
          page++
        ) {
          final pageCandidates =
              candidates.where((candidate) => candidate.$1 == page).toList()
                ..sort((a, b) {
                  final indexComparison = a.$2.compareTo(b.$2);
                  return indexComparison != 0
                      ? indexComparison
                      : a.$3.compareTo(b.$3);
                });
          for (
            var index = 0;
            index < pageCandidates.length &&
                index < ControllerWaveformConfigCodec.slotsPerPage;
            index++
          ) {
            final candidate = pageCandidates[index];
            final waveformId = candidate.$4 ?? rebuiltIdsByKey[candidate.$5!];
            if (waveformId == null) continue;
            replacements.add(
              FavoriteSlotsCompanion.insert(
                channel: channel.name,
                page: page,
                slotIndex: index,
                waveformId: waveformId,
              ),
            );
          }
        }
        await _dao.replaceFavoriteSlotsForChannelInTransaction(
          channel.name,
          replacements,
        );
        if (channelsWithHistoricalSlots.contains(channel) &&
            replacements.isEmpty) {
          await _ensureBlankConfigMarkerInTransaction(channel);
        }
      }
    });
  }

  bool _requiresOfficialCatalogRebuild(
    List<WaveformWithKeyframes> rows,
    Map<String, Waveform> bundledByKey,
    Map<(WaveformChannel, String), Waveform> bundledByLegacyIdentity,
    Set<(WaveformChannel, String)> ambiguousLegacyIdentities,
  ) {
    final rowsByKey = <String, List<WaveformWithKeyframes>>{};
    var requiresRebuild = false;
    for (final row in rows) {
      final bundledWaveform = _bundledOfficialForRow(
        row,
        bundledByKey,
        bundledByLegacyIdentity,
        ambiguousLegacyIdentities,
      );
      if (bundledWaveform == null) {
        if (row.waveform.isBuiltIn || _needsLegacyCustomNormalization(row)) {
          requiresRebuild = true;
        }
        continue;
      }
      final key = bundledWaveform.officialKey!;
      rowsByKey.putIfAbsent(key, () => []).add(row);
      if (!_matchesBundledOfficial(row, bundledWaveform)) {
        requiresRebuild = true;
      }
    }
    for (final entry in bundledByKey.entries) {
      final matchingRows = rowsByKey[entry.key];
      // Missing bundled entries are a normal catalog upgrade: add them
      // without rebuilding otherwise healthy official rows.
      if (matchingRows == null) continue;
      if (matchingRows.length != 1) requiresRebuild = true;
    }
    return requiresRebuild;
  }

  Waveform? _bundledOfficialForRow(
    WaveformWithKeyframes row,
    Map<String, Waveform> bundledByKey,
    Map<(WaveformChannel, String), Waveform> bundledByLegacyIdentity,
    Set<(WaveformChannel, String)> ambiguousLegacyIdentities,
  ) {
    final officialKey = row.waveform.officialKey;
    if (officialKey != null) return bundledByKey[officialKey];
    if (!row.waveform.isBuiltIn) return null;
    final waveform = _toWaveformDomainIfValid(row);
    if (waveform == null) return null;
    final identity = (waveform.channel, waveform.name);
    if (ambiguousLegacyIdentities.contains(identity)) return null;
    return bundledByLegacyIdentity[identity];
  }

  bool _needsLegacyCustomNormalization(WaveformWithKeyframes row) =>
      !row.waveform.isBuiltIn &&
      (row.waveform.kind != WaveformKind.custom.name ||
          row.waveform.officialKey != null ||
          row.waveform.contentRevision != null);

  bool _matchesBundledOfficial(WaveformWithKeyframes row, Waveform bundled) {
    final waveform = row.waveform;
    if (waveform.name != bundled.name ||
        waveform.channel != bundled.channel.name ||
        waveform.durationMs != bundled.durationMs ||
        waveform.signalIntervalMs != bundled.signalIntervalMs ||
        waveform.signalDelayMs != bundled.signalDelayMs ||
        waveform.kind != WaveformKind.official.name ||
        waveform.officialKey != bundled.officialKey ||
        waveform.contentRevision != bundled.contentRevision ||
        !waveform.isBuiltIn ||
        row.keyframes.length != bundled.keyframes.length) {
      return false;
    }
    for (var index = 0; index < row.keyframes.length; index++) {
      final persisted = row.keyframes[index];
      final expected = bundled.keyframes[index];
      if (persisted.timeMs != expected.timeMs ||
          persisted.value != expected.value) {
        return false;
      }
    }
    return true;
  }

  Future<void> _ensureBlankConfigMarkerInTransaction(
    WaveformChannel channel,
  ) async {
    final waveforms = _mapValidWaveforms(
      await _dao.getWaveformsByChannel(channel.name),
    );
    if (_hasBlankConfigMarker(channel, waveforms)) return;
    final now = DateTime.now();
    await _dao.insertWaveform(
      WaveformsCompanion.insert(
        name: '',
        channel: channel.name,
        durationMs: const Value(0),
        signalIntervalMs: const Value(200),
        signalDelayMs: const Value(0),
        kind: const Value('custom'),
        officialKey: const Value(null),
        contentRevision: const Value(null),
        isBuiltIn: const Value(false),
        createdAt: Value(now),
        updatedAt: Value(now),
      ),
    );
  }

  // --- 波形 CRUD ---

  @override
  Future<List<Waveform>> getAllWaveforms() async {
    final rows = await _dao.getAllWaveforms();
    return _mapValidWaveforms(rows);
  }

  @override
  Future<List<Waveform>> getWaveformsByChannel(WaveformChannel channel) async {
    final rows = await _dao.getWaveformsByChannel(channel.name);
    return _mapValidWaveforms(rows);
  }

  @override
  Future<Waveform?> getWaveformById(int id) async {
    final row = await _dao.getWaveformById(id);
    return row != null ? _toWaveformDomainIfValid(row) : null;
  }

  @override
  Future<int> saveWaveform(Waveform waveform) async {
    if (waveform.effectiveKind != WaveformKind.custom) {
      throw ArgumentError('Official waveforms must be changed by catalog sync');
    }
    return _runWrite(
      'controller.waveform.save',
      () => _saveWaveformUnchecked(waveform),
    );
  }

  Future<int> _saveWaveformUnchecked(Waveform waveform) {
    return _dao.runInTransaction(
      () => _saveWaveformUncheckedInTransaction(waveform),
    );
  }

  Future<int> _saveWaveformUncheckedInTransaction(Waveform waveform) async {
    final normalizedKeyframes = _normalizeKeyframes(waveform.keyframes);
    final persistedKind = waveform.effectiveKind;
    final sameChannel = await _dao.getWaveformsByChannel(waveform.channel.name);
    final duplicate = sameChannel.any((row) {
      final existing = _toWaveformDomainIfValid(row);
      return existing != null &&
          row.waveform.id != waveform.id &&
          row.waveform.name.trim() == waveform.name.trim() &&
          existing.effectiveKind == persistedKind;
    });
    if (duplicate) {
      throw StateError('Waveform name already exists in this channel');
    }

    if (waveform.id == 0) {
      final now = DateTime.now();
      final waveformId = await _dao.insertWaveform(
        WaveformsCompanion.insert(
          name: waveform.name,
          channel: waveform.channel.name,
          durationMs: Value(waveform.durationMs),
          signalIntervalMs: Value(waveform.signalIntervalMs),
          signalDelayMs: Value(waveform.signalDelayMs),
          kind: Value(persistedKind.name),
          officialKey: Value(waveform.officialKey),
          contentRevision: Value(waveform.contentRevision),
          isBuiltIn: Value(persistedKind == WaveformKind.official),
          createdAt: Value(now),
          updatedAt: Value(now),
        ),
      );
      if (normalizedKeyframes.isNotEmpty) {
        await _dao.insertKeyframes(
          normalizedKeyframes
              .map(
                (kf) => WaveformKeyframesCompanion.insert(
                  waveformId: waveformId,
                  timeMs: kf.timeMs,
                  value: kf.value,
                ),
              )
              .toList(),
        );
      }
      return waveformId;
    }

    if (await _dao.getWaveformById(waveform.id) == null) {
      throw StateError('Cannot update a waveform that does not exist');
    }

    await _dao.updateWaveform(
      WaveformsCompanion(
        id: Value(waveform.id),
        name: Value(waveform.name),
        channel: Value(waveform.channel.name),
        durationMs: Value(waveform.durationMs),
        signalIntervalMs: Value(waveform.signalIntervalMs),
        signalDelayMs: Value(waveform.signalDelayMs),
        kind: Value(persistedKind.name),
        officialKey: Value(waveform.officialKey),
        contentRevision: Value(waveform.contentRevision),
        isBuiltIn: Value(persistedKind == WaveformKind.official),
      ),
    );

    await _dao.deleteKeyframesForWaveform(waveform.id);
    if (normalizedKeyframes.isNotEmpty) {
      await _dao.insertKeyframes(
        normalizedKeyframes
            .map(
              (kf) => WaveformKeyframesCompanion.insert(
                waveformId: waveform.id,
                timeMs: kf.timeMs,
                value: kf.value,
              ),
            )
            .toList(),
      );
    }
    return waveform.id;
  }

  @override
  Future<void> deleteWaveform(int id) => _runWrite(
    'controller.waveform.delete',
    () => _dao.runInTransaction(() async {
      final waveform = await getWaveformById(id);
      if (waveform?.effectiveKind != WaveformKind.custom) {
        throw ArgumentError(
          'Official waveforms must be removed by catalog sync',
        );
      }
      await _dao.deleteWaveformInTransaction(id);
    }),
  );

  @override
  Future<void> applyOfficialCatalogChanges(
    List<OfficialWaveformChange> changes,
  ) => _runWrite(
    'controller.catalog.apply-changes',
    () => _dao.runInTransaction(
      () => _applyOfficialCatalogChangesInTransaction(changes),
    ),
  );

  Future<void> _applyOfficialCatalogChangesInTransaction(
    List<OfficialWaveformChange> changes,
  ) async {
    for (final change in changes) {
      final key = change.officialKey;
      if (key == null || key.isEmpty) {
        throw ArgumentError('Official catalog change requires officialKey');
      }
      switch (change.type) {
        case OfficialWaveformChangeType.upsert:
          final incoming = change.waveform;
          if (incoming == null ||
              incoming.effectiveKind != WaveformKind.official) {
            throw ArgumentError(
              'Official upsert requires an official waveform',
            );
          }
          final existing = await _dao.getWaveformByOfficialKey(key);
          if (existing != null &&
              existing.waveform.channel != incoming.channel.name) {
            throw OfficialCatalogDataConflictException(
              'An official waveform cannot change channel',
            );
          }
          await _saveWaveformUncheckedInTransaction(
            incoming.copyWith(
              id: existing?.waveform.id ?? 0,
              kind: WaveformKind.official,
              isBuiltIn: true,
            ),
          );
        case OfficialWaveformChangeType.delete:
          final existing = await _dao.getWaveformByOfficialKey(key);
          if (existing != null &&
              existing.waveform.kind == WaveformKind.official.name) {
            await _dao.deleteFavoriteSlotsForWaveform(existing.waveform.id);
            await _dao.deleteWaveform(existing.waveform.id);
          }
      }
    }
  }

  // --- 常用波形配置 ---

  @override
  Future<List<FavoriteSlot>> getAllFavoriteSlots() async {
    // final rows = await _dao.getAllFavoriteSlots();
    // return rows
    //     .map(
    //       (r) => FavoriteSlot(
    //         channel: r.channel,
    //         page: r.page,
    //         index: r.slotIndex,
    //         waveformId: r.waveformId,
    //       ),
    //     )
    //     .toList();
    final rows = await _dao.getAllFavoriteSlots();
    return rows.map(_mapFavoriteSlotIfValid).nonNulls.toList();
  }

  @override
  Future<List<FavoriteSlot>> getFavoriteSlotsByChannel(
    WaveformChannel channel,
  ) async {
    // final rows = await _dao.getFavoriteSlotsByChannel(channel.name);
    // return rows
    //     .map(
    //       (r) => FavoriteSlot(
    //         channel: r.channel,
    //         page: r.page,
    //         index: r.slotIndex,
    //         waveformId: r.waveformId,
    //       ),
    //     )
    //     .toList();
    final rows = await _dao.getFavoriteSlotsByChannel(channel.name);
    return rows.map(_mapFavoriteSlotIfValid).nonNulls.toList();
  }

  @override
  Future<void> setFavoriteSlot(FavoriteSlot slot) => _runWrite(
    'controller.slot.set',
    () => _dao.upsertFavoriteSlot(
      FavoriteSlotsCompanion.insert(
        channel: slot.channel.name,
        page: slot.page,
        slotIndex: slot.index,
        waveformId: slot.waveformId,
      ),
    ),
  );

  @override
  Future<void> removeFavoriteSlot({
    required WaveformChannel channel,
    required int page,
    required int index,
  }) => _runWrite(
    'controller.slot.remove',
    () => _dao.runInTransaction(() async {
      await _dao.deleteFavoriteSlot(channel.name, page, index);

      final remaining = await _dao.getFavoriteSlotsByChannel(channel.name);
      final pageSlots =
          remaining.where((s) => s.page == page).toList()
            ..sort((a, b) => a.slotIndex.compareTo(b.slotIndex));

      final reindexed = <FavoriteSlotsCompanion>[];
      for (var i = 0; i < pageSlots.length; i++) {
        reindexed.add(
          FavoriteSlotsCompanion.insert(
            channel: channel.name,
            page: page,
            slotIndex: i,
            waveformId: pageSlots[i].waveformId,
          ),
        );
      }
      await _dao.updateSlotsOnPageInTransaction(channel.name, page, reindexed);
    }),
  );

  @override
  Future<void> reorderFavoriteSlotsOnPage(
    WaveformChannel channel,
    int page,
    List<FavoriteSlot> slots,
  ) => _runWrite(
    'controller.slot.reorder-page',
    () => _dao.updateSlotsOnPage(
      channel.name,
      page,
      slots
          .map(
            (s) => FavoriteSlotsCompanion.insert(
              channel: channel.name,
              page: page,
              slotIndex: s.index,
              waveformId: s.waveformId,
            ),
          )
          .toList(),
    ),
  );

  @override
  Future<void> replaceFavoriteSlotsForChannel(
    WaveformChannel channel,
    List<FavoriteSlot> slots,
  ) => _runWrite(
    'controller.slot.replace-channel',
    () => _dao.runInTransaction(
      () => _replaceFavoriteSlotsForChannelInTransaction(channel, slots),
    ),
  );

  Future<void> _replaceFavoriteSlotsForChannelInTransaction(
    WaveformChannel channel,
    List<FavoriteSlot> slots,
  ) => _dao.replaceFavoriteSlotsForChannelInTransaction(
    channel.name,
    slots
        .map(
          (slot) => FavoriteSlotsCompanion.insert(
            channel: channel.name,
            page: slot.page,
            slotIndex: slot.index,
            waveformId: slot.waveformId,
          ),
        )
        .toList(),
  );

  @override
  Future<bool> syncChannelConfigFromRemoteResponse(
    WaveformChannel channel,
    Map<String, dynamic> response,
  ) async {
    final decodedSlots = ControllerWaveformConfigCodec.decodeRemoteSlots(
      channel: channel,
      response: response,
    );
    if (decodedSlots == null) {
      return false;
    }

    return _runWrite(
      'controller.config.apply-legacy-remote-response',
      () => _dao.runInTransaction(
        () => _syncChannelConfigFromRemoteSlotsInTransaction(
          channel,
          decodedSlots,
        ),
      ),
    );
  }

  Future<bool> _syncChannelConfigFromRemoteSlotsInTransaction(
    WaveformChannel channel,
    List<DecodedWaveformSlot> decodedSlots,
  ) async {
    final existingWaveforms = _mapValidWaveforms(
      await _dao.getWaveformsByChannel(channel.name),
    );
    final existingByName = <String, Waveform>{
      for (final waveform in existingWaveforms) waveform.name.trim(): waveform,
    };
    final officialByKey = <String, Waveform>{
      for (final waveform in existingWaveforms)
        if (waveform.effectiveKind == WaveformKind.official &&
            waveform.officialKey != null)
          waveform.officialKey!: waveform,
    };

    // Official references are stable identities. Validate all of them before
    // writing any custom waveform or replacing favorite slots.
    for (final decodedSlot in decodedSlots) {
      final officialKey = decodedSlot.officialKey;
      if (officialKey == null) {
        continue;
      }
      final official = officialByKey[officialKey];
      if (official == null || official.channel != channel) {
        return false;
      }
    }

    final favoriteSlots = <FavoriteSlot>[];
    for (final decodedSlot in decodedSlots) {
      if (decodedSlot.isEmpty) {
        continue;
      }

      final waveformName = decodedSlot.waveform.name.trim();
      final officialKey = decodedSlot.officialKey;
      final int waveformId;
      if (officialKey != null) {
        // A keyed official reference must never overwrite catalog content.
        waveformId = officialByKey[officialKey]!.id;
      } else {
        // Legacy responses do not carry officialKey. Match their name against
        // the local record for compatibility, but always retain local content.
        final existing = existingByName[waveformName];
        if (existing != null) {
          waveformId = existing.id;
        } else {
          if (decodedSlot.waveform.effectiveKind != WaveformKind.custom) {
            throw ArgumentError(
              'Legacy remote waveform must be a custom waveform',
            );
          }
          waveformId = await _saveWaveformUncheckedInTransaction(
            decodedSlot.waveform,
          );
          existingByName[waveformName] = decodedSlot.waveform.copyWith(
            id: waveformId,
          );
        }
      }
      favoriteSlots.add(
        FavoriteSlot(
          channel: channel,
          page: decodedSlot.page,
          index: decodedSlot.index,
          waveformId: waveformId,
        ),
      );
    }

    if (favoriteSlots.isEmpty) {
      final blankMarker = existingByName[''];
      await _saveWaveformUncheckedInTransaction(
        Waveform(
          id: blankMarker?.id ?? 0,
          name: '',
          channel: channel,
          durationMs: 0,
          signalIntervalMs: 200,
          signalDelayMs: 0,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: const [],
        ),
      );
    }

    await _replaceFavoriteSlotsForChannelInTransaction(channel, favoriteSlots);
    return true;
  }

  @override
  Future<void> ensureLocalChannelConfig(WaveformChannel channel) => _runWrite(
    'controller.config.ensure-local',
    () => _dao.runInTransaction(
      () => _ensureLocalChannelConfigInTransaction(channel),
    ),
  );

  Future<void> _ensureLocalChannelConfigInTransaction(
    WaveformChannel channel,
  ) async {
    final channelSlots = await _dao.getFavoriteSlotsByChannel(channel.name);
    if (channelSlots.isNotEmpty) {
      return;
    }

    final channelWaveforms = _mapValidWaveforms(
      await _dao.getWaveformsByChannel(channel.name),
    );
    if (_hasBlankConfigMarker(channel, channelWaveforms)) {
      return;
    }

    await _seedDebugFavoriteSlotsForChannel(channel, channelWaveforms);
  }

  @override
  Future<WaveformConfigSnapshot> getLocalChannelConfigSnapshot(
    WaveformChannel channel,
  ) async {
    final slots = await getFavoriteSlotsByChannel(channel);
    final waveforms = await getWaveformsByChannel(channel);
    return ControllerWaveformConfigCodec.snapshotFromLocal(
      channel,
      slots,
      waveforms,
    );
  }

  @override
  Future<WaveformConfigLocalGuard> getLocalChannelConfigGuard(
    WaveformChannel channel,
  ) async {
    final snapshot = await getLocalChannelConfigSnapshot(channel);
    final state = await _dao.getWaveformConfigSyncState(channel.name);
    return WaveformConfigLocalGuard(
      channel: channel,
      hash: snapshot.hash,
      revision: state?.localRevision ?? 0,
    );
  }

  @override
  Future<Map<String, dynamic>> buildLocalChannelConfigSavePayload(
    WaveformChannel channel,
  ) async {
    final slots = await getFavoriteSlotsByChannel(channel);
    final waveforms = await getWaveformsByChannel(channel);
    final byId = {for (final waveform in waveforms) waveform.id: waveform};
    final byPosition = {
      for (final slot in slots) (slot.page, slot.index): slot.waveformId,
    };
    final pages = List.generate(
      ControllerWaveformConfigCodec.totalPages,
      (page) => List.generate(
        ControllerWaveformConfigCodec.slotsPerPage,
        (index) =>
            byId[byPosition[(page, index)]] ??
            Waveform(id: 0, name: '', channel: channel),
      ),
    );
    return ControllerWaveformConfigCodec.buildSavePayload(pages);
  }

  @override
  Future<WaveformConfigSnapshot?> decodeRemoteChannelConfigSnapshot(
    WaveformChannel channel,
    Map<String, dynamic> response,
  ) async {
    final slots = ControllerWaveformConfigCodec.decodeRemoteSlots(
      channel: channel,
      response: response,
    );
    if (slots == null) return null;
    final waveforms = await getWaveformsByChannel(channel);
    final officialKeys = {
      for (final waveform in waveforms)
        if (waveform.effectiveKind == WaveformKind.official &&
            waveform.officialKey != null)
          waveform.officialKey!,
    };
    final officialKeysByName = {
      for (final waveform in waveforms)
        if (waveform.effectiveKind == WaveformKind.official &&
            waveform.officialKey != null)
          waveform.name.trim(): waveform.officialKey!,
    };
    if (slots.any(
      (slot) =>
          slot.officialKey != null && !officialKeys.contains(slot.officialKey),
    )) {
      return null;
    }
    return ControllerWaveformConfigCodec.snapshotFromRemoteSlots(
      channel,
      slots,
      officialKeysByName: officialKeysByName,
    );
  }

  @override
  Future<void> recordRemoteChannelCheck({
    required WaveformChannel channel,
    required WaveformConfigSnapshot remoteSnapshot,
    required String localHash,
  }) {
    final differs = remoteSnapshot.hash != localHash;
    return _runWrite(
      'controller.config.record-remote-check',
      () => _dao.upsertWaveformConfigSyncState(
        db.WaveformConfigSyncStatesCompanion(
          channel: Value(channel.name),
          lastSeenRemoteHash: Value(remoteSnapshot.hash),
          lastSuccessfulCheckAt: Value(DateTime.now()),
          pendingRemoteHash: Value(differs ? remoteSnapshot.hash : null),
          pendingRemoteSnapshot: Value(
            differs ? remoteSnapshot.canonicalJson : null,
          ),
          pendingRemoteFetchedAt: Value(differs ? DateTime.now() : null),
          pendingNeedsReconciliation: const Value(false),
          lastSyncError: const Value(null),
        ),
      ),
    );
  }

  @override
  Future<void> recordRemoteChannelCheckFailure(
    WaveformChannel channel,
    Object error,
  ) => _runWrite(
    'controller.config.record-remote-check-failure',
    () => _dao.upsertWaveformConfigSyncState(
      db.WaveformConfigSyncStatesCompanion(
        channel: Value(channel.name),
        lastSyncError: Value(error.toString()),
      ),
    ),
  );

  @override
  Future<void> recordDeferredRemoteChannelCheck({
    required WaveformChannel channel,
    required WaveformConfigSnapshot remoteSnapshot,
  }) => _runWrite(
    'controller.config.record-deferred-remote-check',
    () => _dao.upsertWaveformConfigSyncState(
      db.WaveformConfigSyncStatesCompanion(
        channel: Value(channel.name),
        lastSeenRemoteHash: Value(remoteSnapshot.hash),
        lastSuccessfulCheckAt: Value(DateTime.now()),
        pendingRemoteHash: Value(remoteSnapshot.hash),
        pendingRemoteSnapshot: Value(remoteSnapshot.canonicalJson),
        pendingRemoteFetchedAt: Value(DateTime.now()),
        pendingNeedsReconciliation: const Value(true),
        lastSyncError: const Value(null),
      ),
    ),
  );

  @override
  Future<void> clearRemoteChannelCheckCache(WaveformChannel channel) =>
      _runWrite(
        'controller.config.clear-remote-cache',
        () => _dao.upsertWaveformConfigSyncState(
          db.WaveformConfigSyncStatesCompanion(
            channel: Value(channel.name),
            lastSeenRemoteHash: const Value(null),
            lastSuccessfulCheckAt: const Value(null),
            pendingRemoteHash: const Value(null),
            pendingRemoteSnapshot: const Value(null),
            pendingRemoteFetchedAt: const Value(null),
            pendingNeedsReconciliation: const Value(false),
            lastSyncError: const Value(null),
          ),
        ),
      );

  @override
  Future<PendingWaveformConfigUpload> enqueueLatestLocalUpload(
    WaveformChannel channel,
  ) => _runWrite('controller.config.enqueue-local-upload', () async {
    final snapshot = await getLocalChannelConfigSnapshot(channel);
    final current = await _dao.getWaveformConfigSyncState(channel.name);
    final revision = (current?.localRevision ?? 0) + 1;
    await _dao.upsertWaveformConfigSyncState(
      db.WaveformConfigSyncStatesCompanion(
        channel: Value(channel.name),
        localRevision: Value(revision),
        pendingLocalUploadSnapshot: Value(snapshot.canonicalJson),
        pendingLocalUploadHash: Value(snapshot.hash),
        pendingLocalUploadRevision: Value(revision),
      ),
    );
    return PendingWaveformConfigUpload(snapshot: snapshot, revision: revision);
  });

  @override
  Future<PendingWaveformConfigUpload?> getPendingLocalUpload(
    WaveformChannel channel,
  ) async {
    final state = await _dao.getWaveformConfigSyncState(channel.name);
    final source = state?.pendingLocalUploadSnapshot;
    final revision = state?.pendingLocalUploadRevision;
    if (source == null || revision == null) return null;
    return PendingWaveformConfigUpload(
      snapshot: WaveformConfigSnapshot.fromCanonicalJson(source),
      revision: revision,
    );
  }

  @override
  Future<void> completePendingLocalUpload(
    WaveformChannel channel, {
    required int revision,
    required String hash,
  }) => _runWrite('controller.config.complete-local-upload', () async {
    final current = await _dao.getWaveformConfigSyncState(channel.name);
    if (current?.pendingLocalUploadRevision != revision ||
        current?.pendingLocalUploadHash != hash) {
      return;
    }
    await _dao.upsertWaveformConfigSyncState(
      db.WaveformConfigSyncStatesCompanion(
        channel: Value(channel.name),
        pendingLocalUploadSnapshot: const Value(null),
        pendingLocalUploadHash: const Value(null),
        pendingLocalUploadRevision: const Value(null),
      ),
    );
  });

  @override
  Future<WaveformConfigSnapshot?> getPendingRemoteChannelConfig(
    WaveformChannel channel,
  ) async {
    final state = await _dao.getWaveformConfigSyncState(channel.name);
    final source = state?.pendingRemoteSnapshot;
    return source == null
        ? null
        : WaveformConfigSnapshot.fromCanonicalJson(source);
  }

  @override
  Future<void> clearPendingRemoteChannelConfig(WaveformChannel channel) =>
      _runWrite(
        'controller.config.clear-pending-remote',
        () => _dao.upsertWaveformConfigSyncState(
          db.WaveformConfigSyncStatesCompanion(
            channel: Value(channel.name),
            pendingRemoteHash: const Value(null),
            pendingRemoteSnapshot: const Value(null),
            pendingRemoteFetchedAt: const Value(null),
          ),
        ),
      );

  @override
  Future<bool> applyPendingRemoteChannelConfig(
    WaveformConfigSnapshot snapshot,
  ) async {
    // Legacy callers did not display a conflict dialog, so their expected
    // baseline is captured immediately before the transaction.
    final guard = await getLocalChannelConfigGuard(snapshot.channel);
    final outcome = await applyLatestRemoteChannelConfig(
      snapshot: snapshot,
      expectedLocal: guard,
    );
    return outcome == WaveformConfigCloudApplyOutcome.applied ||
        outcome == WaveformConfigCloudApplyOutcome.alreadyMatched;
  }

  @override
  Future<WaveformConfigCloudApplyOutcome> applyLatestRemoteChannelConfig({
    required WaveformConfigSnapshot snapshot,
    required WaveformConfigLocalGuard expectedLocal,
  }) => _runWrite(
    'controller.config.apply-remote',
    () => _dao.runInTransaction(() async {
      // This path intentionally does not call syncChannelConfigFromRemoteResponse.
      // That legacy API-response adapter owns several nested save/replace
      // operations, which makes the cloud-apply transaction boundary opaque.
      final channel = snapshot.channel;
      if (expectedLocal.channel != channel ||
          !_hasValidSnapshotShape(snapshot)) {
        return WaveformConfigCloudApplyOutcome.invalid;
      }

      // This check and all following writes share one transaction. A local save
      // can therefore run either before us (and be protected below) or after us,
      // but can never be silently overwritten between comparison and commit.
      final currentLocal = await getLocalChannelConfigSnapshot(channel);
      final syncState = await _dao.getWaveformConfigSyncState(channel.name);
      final currentRevision = syncState?.localRevision ?? 0;
      if (currentLocal.hash == snapshot.hash) {
        await _dao.upsertWaveformConfigSyncState(
          db.WaveformConfigSyncStatesCompanion(
            channel: Value(channel.name),
            lastSeenRemoteHash: Value(snapshot.hash),
            lastSuccessfulCheckAt: Value(DateTime.now()),
            pendingRemoteHash: const Value(null),
            pendingRemoteSnapshot: const Value(null),
            pendingRemoteFetchedAt: const Value(null),
            pendingNeedsReconciliation: const Value(false),
            lastSyncError: const Value(null),
          ),
        );
        return WaveformConfigCloudApplyOutcome.alreadyMatched;
      }
      if (currentLocal.hash != expectedLocal.hash ||
          currentRevision != expectedLocal.revision) {
        final keepExistingOutbox =
            syncState?.pendingLocalUploadHash == currentLocal.hash &&
            syncState?.pendingLocalUploadRevision != null;
        final nextRevision = currentRevision + 1;
        await _dao.upsertWaveformConfigSyncState(
          db.WaveformConfigSyncStatesCompanion(
            channel: Value(channel.name),
            lastSeenRemoteHash: Value(snapshot.hash),
            lastSuccessfulCheckAt: Value(DateTime.now()),
            pendingRemoteHash: Value(snapshot.hash),
            pendingRemoteSnapshot: Value(snapshot.canonicalJson),
            pendingRemoteFetchedAt: Value(DateTime.now()),
            pendingNeedsReconciliation: const Value(false),
            lastSyncError: const Value(null),
            localRevision:
                keepExistingOutbox ? const Value.absent() : Value(nextRevision),
            pendingLocalUploadSnapshot:
                keepExistingOutbox
                    ? const Value.absent()
                    : Value(currentLocal.canonicalJson),
            pendingLocalUploadHash:
                keepExistingOutbox
                    ? const Value.absent()
                    : Value(currentLocal.hash),
            pendingLocalUploadRevision:
                keepExistingOutbox ? const Value.absent() : Value(nextRevision),
          ),
        );
        return WaveformConfigCloudApplyOutcome.localChanged;
      }

      final existing = _mapValidWaveforms(
        await _dao.getWaveformsByChannel(channel.name),
      );
      final officialByKey = <String, Waveform>{
        for (final waveform in existing)
          if (waveform.effectiveKind == WaveformKind.official &&
              waveform.officialKey != null)
            waveform.officialKey!: waveform,
      };
      final customByName = <String, Waveform>{
        for (final waveform in existing)
          if (waveform.effectiveKind == WaveformKind.custom)
            waveform.name.trim(): waveform,
      };
      final existingByName = <String, Waveform>{
        for (final waveform in existing) waveform.name.trim(): waveform,
      };

      // Validate the complete snapshot before the first write. Unknown official
      // identities and ambiguous custom names are invalid remote data.
      for (final slot in snapshot.slots) {
        final officialKey = slot.officialKey;
        if (officialKey != null && !officialByKey.containsKey(officialKey)) {
          return WaveformConfigCloudApplyOutcome.invalid;
        }
        final customName = slot.name;
        if (customName != null && customName.trim().isEmpty) {
          return WaveformConfigCloudApplyOutcome.invalid;
        }
        if (customName != null) {
          final occupied = existingByName[customName.trim()];
          if (occupied != null &&
              occupied.effectiveKind != WaveformKind.custom) {
            return WaveformConfigCloudApplyOutcome.invalid;
          }
        }
      }

      final slots = <FavoriteSlot>[];
      for (final slot in snapshot.slots) {
        final officialKey = slot.officialKey;
        if (officialKey != null) {
          slots.add(
            FavoriteSlot(
              channel: channel,
              page: slot.page,
              index: slot.index,
              waveformId: officialByKey[officialKey]!.id,
            ),
          );
          continue;
        }

        final customName = slot.name;
        if (customName == null) continue;
        final waveformId = await _upsertRemoteCustomWaveformInTransaction(
          channel: channel,
          name: customName.trim(),
          sliderValues: slot.sliderValues,
          existing: customByName[customName.trim()],
        );
        customByName[customName.trim()] = Waveform(
          id: waveformId,
          name: customName.trim(),
          channel: channel,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        );
        slots.add(
          FavoriteSlot(
            channel: channel,
            page: slot.page,
            index: slot.index,
            waveformId: waveformId,
          ),
        );
      }

      await _dao.replaceFavoriteSlotsForChannelInTransaction(
        channel.name,
        slots
            .map(
              (slot) => FavoriteSlotsCompanion.insert(
                channel: channel.name,
                page: slot.page,
                slotIndex: slot.index,
                waveformId: slot.waveformId,
              ),
            )
            .toList(growable: false),
      );
      await _dao.upsertWaveformConfigSyncState(
        db.WaveformConfigSyncStatesCompanion(
          channel: Value(channel.name),
          lastSeenRemoteHash: Value(snapshot.hash),
          lastSuccessfulCheckAt: Value(DateTime.now()),
          pendingRemoteHash: const Value(null),
          pendingRemoteSnapshot: const Value(null),
          pendingRemoteFetchedAt: const Value(null),
          pendingNeedsReconciliation: const Value(false),
          lastSyncError: const Value(null),
        ),
      );
      return WaveformConfigCloudApplyOutcome.applied;
    }),
  );

  bool _hasValidSnapshotShape(WaveformConfigSnapshot snapshot) {
    if (snapshot.slots.length != ControllerWaveformConfigCodec.totalSlots) {
      return false;
    }
    final positions = <(int, int)>{};
    for (final slot in snapshot.slots) {
      if (slot.page < 0 ||
          slot.page >= ControllerWaveformConfigCodec.totalPages ||
          slot.index < 0 ||
          slot.index >= ControllerWaveformConfigCodec.slotsPerPage ||
          !positions.add((slot.page, slot.index))) {
        return false;
      }
      final kinds =
          [
            slot.officialKey != null,
            slot.name != null,
          ].where((present) => present).length;
      if (kinds > 1) return false;
    }
    return true;
  }

  Future<int> _upsertRemoteCustomWaveformInTransaction({
    required WaveformChannel channel,
    required String name,
    required List<List<int>> sliderValues,
    required Waveform? existing,
  }) async {
    final keyframes = <WaveformKeyframe>[];
    for (var row = 0; row < sliderValues.length; row++) {
      for (var index = 0; index < sliderValues[row].length; index++) {
        keyframes.add(
          WaveformKeyframe(
            timeMs:
                row * ControllerWaveformConfigCodec.sliderRowDurationMs +
                (index + 1) * ControllerWaveformConfigCodec.sliderStepMs,
            value: sliderValues[row][index],
          ),
        );
      }
    }
    final durationMs =
        sliderValues.isEmpty
            ? 0
            : sliderValues.length *
                ControllerWaveformConfigCodec.sliderRowDurationMs;
    final now = DateTime.now();
    final waveformId =
        existing?.id ??
        await _dao.insertWaveform(
          WaveformsCompanion.insert(
            name: name,
            channel: channel.name,
            durationMs: Value(durationMs),
            signalIntervalMs: const Value(200),
            signalDelayMs: const Value(0),
            kind: const Value('custom'),
            officialKey: const Value(null),
            contentRevision: const Value(null),
            isBuiltIn: const Value(false),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    if (existing != null) {
      await _dao.updateWaveform(
        WaveformsCompanion(
          id: Value(waveformId),
          name: Value(name),
          channel: Value(channel.name),
          durationMs: Value(durationMs),
          signalIntervalMs: const Value(200),
          signalDelayMs: const Value(0),
          kind: const Value('custom'),
          officialKey: const Value(null),
          contentRevision: const Value(null),
          isBuiltIn: const Value(false),
        ),
      );
      await _dao.deleteKeyframesForWaveform(waveformId);
    }
    if (keyframes.isNotEmpty) {
      await _dao.insertKeyframes(
        keyframes
            .map(
              (keyframe) => WaveformKeyframesCompanion.insert(
                waveformId: waveformId,
                timeMs: keyframe.timeMs,
                value: keyframe.value,
              ),
            )
            .toList(growable: false),
      );
    }
    return waveformId;
  }

  // --- 设备绑定 ---

  @override
  Future<DeviceBinding?> getActiveDeviceBinding() async {
    final row = await _userDao.getActiveDeviceBinding();
    return row != null ? _toDeviceBindingDomain(row) : null;
  }

  @override
  Future<List<DeviceBinding>> getAllDeviceBindings() async {
    final rows = await _userDao.getAllDeviceBindings();
    return rows.map(_toDeviceBindingDomain).toList();
  }

  @override
  Future<void> saveDeviceBinding(DeviceBinding binding) => _runWrite(
    'controller.device-binding.save',
    () => _userDao.runInTransaction(() async {
      await _userDao.deactivateAllBindings();
      await _userDao.saveDeviceBinding(
        DeviceBindingsCompanion.insert(
          deviceId: binding.deviceId,
          deviceName: binding.deviceName,
        ),
      );
    }),
  );

  @override
  Future<void> deactivateAllBindings() => _runWrite(
    'controller.device-binding.deactivate-all',
    _userDao.deactivateAllBindings,
  );

  Future<void> _ensureDefaultFavoriteSlots({
    required WaveformChannel channel,
    required List<Waveform> waveforms,
    required List<db.FavoriteSlot> existingSlots,
    required List<String> orderedNames,
  }) async {
    final channelSlots =
        existingSlots.where((slot) => slot.channel == channel.name).toList();
    if (channelSlots.isNotEmpty || _hasBlankConfigMarker(channel, waveforms)) {
      return;
    }

    await _seedDebugFavoriteSlotsForChannel(channel, waveforms, orderedNames);
  }

  Future<void> _seedDebugFavoriteSlotsForChannel(
    WaveformChannel channel, [
    List<Waveform>? allWaveforms,
    List<String>? orderedNames,
  ]) async {
    final waveforms =
        allWaveforms ?? _mapValidWaveforms(await _dao.getAllWaveforms());
    final channelSlots = await _dao.getFavoriteSlotsByChannel(channel.name);
    if (channelSlots.isNotEmpty || _hasBlankConfigMarker(channel, waveforms)) {
      return;
    }

    final names =
        orderedNames ?? ControllerDebugWaveformPresets.orderedNamesFor(channel);
    final orderedWaveforms = <Waveform>[];
    for (final name in names) {
      for (final waveform in waveforms) {
        if (waveform.channel == channel && waveform.name == name) {
          orderedWaveforms.add(waveform);
          break;
        }
      }
    }

    final favoriteSlots = <FavoriteSlot>[];
    var nextWaveformIndex = 0;
    for (var page = 0; page < 3; page++) {
      for (var index = 0; index < 4; index++) {
        if (nextWaveformIndex >= orderedWaveforms.length) {
          await _replaceFavoriteSlotsForChannelInTransaction(
            channel,
            favoriteSlots,
          );
          return;
        }
        favoriteSlots.add(
          FavoriteSlot(
            channel: channel,
            page: page,
            index: index,
            waveformId: orderedWaveforms[nextWaveformIndex++].id,
          ),
        );
      }
    }

    await _replaceFavoriteSlotsForChannelInTransaction(channel, favoriteSlots);
  }

  bool _hasBlankConfigMarker(
    WaveformChannel channel,
    List<Waveform> waveforms,
  ) {
    return waveforms.any(
      (waveform) =>
          waveform.channel == channel &&
          waveform.effectiveKind == WaveformKind.custom &&
          waveform.name.trim().isEmpty,
    );
  }

  List<WaveformKeyframe> _normalizeKeyframes(List<WaveformKeyframe> keyframes) {
    if (keyframes.isEmpty) {
      return const [];
    }

    final deduplicatedByTime = <int, WaveformKeyframe>{};
    for (final keyframe in keyframes) {
      deduplicatedByTime[keyframe.timeMs] = keyframe;
    }

    final normalized =
        deduplicatedByTime.values.toList()
          ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return WaveformStrengthPolicy.normalizeCustomKeyframes(normalized);
  }

  // --- 使用日志 ---

  @override
  Future<void> insertUsageLog(UsageLog log) => _runWrite(
    'controller.usage.insert',
    () => _dao.insertUsageLog(
      UsageLogsCompanion.insert(
        startTime: log.startTime,
        signalMode: log.signalMode,
        waveformId: log.waveformId,
        intensityLevel: log.intensityLevel,
        durationMs: log.durationMs,
        deviceModel: Value(log.deviceModel),
        deviceSerial: Value(log.deviceSerial),
      ),
    ),
  );

  @override
  Future<List<UsageLog>> getUnsynced() async {
    final rows = await _dao.getUnsyncedLogs();
    return rows
        .map(
          (r) => UsageLog(
            id: r.id,
            startTime: r.startTime,
            signalMode: r.signalMode,
            waveformId: r.waveformId,
            intensityLevel: r.intensityLevel,
            durationMs: r.durationMs,
            deviceModel: r.deviceModel,
            deviceSerial: r.deviceSerial,
          ),
        )
        .toList();
  }

  @override
  Future<void> markSynced(List<int> ids) =>
      _runWrite('controller.usage.mark-synced', () => _dao.markLogsSynced(ids));

  @override
  Future<void> deleteUsageLogs(List<int> ids) =>
      _runWrite('controller.usage.delete', () => _dao.deleteUsageLogs(ids));

  // --- 云同步 ---

  @override
  Future<void> syncToCloud() async {
    // TODO: 依赖后端 API 就绪后实现
  }

  @override
  Future<void> syncFromCloud() async {
    // TODO: 依赖后端 API 就绪后实现
  }

  // --- 转换工具 ---

  List<Waveform> _mapValidWaveforms(Iterable<WaveformWithKeyframes> rows) =>
      rows.map(_toWaveformDomainIfValid).nonNulls.toList();

  Waveform? _toWaveformDomainIfValid(WaveformWithKeyframes row) {
    final channel = _parseChannel(row.waveform.channel);
    final kind = _parseKind(row.waveform.kind);
    if (channel == null || kind == null) return null;
    return Waveform(
      id: row.waveform.id,
      name: row.waveform.name,
      channel: channel,
      durationMs: row.waveform.durationMs,
      signalIntervalMs: row.waveform.signalIntervalMs,
      signalDelayMs: row.waveform.signalDelayMs,
      kind: kind,
      officialKey: row.waveform.officialKey,
      contentRevision: row.waveform.contentRevision,
      isBuiltIn: row.waveform.isBuiltIn,
      keyframes:
          row.keyframes
              .map((kf) => WaveformKeyframe(timeMs: kf.timeMs, value: kf.value))
              .toList(),
    );
  }

  WaveformChannel? _parseChannel(String value) {
    for (final channel in WaveformChannel.values) {
      if (channel.name == value) return channel;
    }
    return null;
  }

  WaveformKind? _parseKind(String value) {
    for (final kind in WaveformKind.values) {
      if (kind.name == value) return kind;
    }
    return null;
  }

  bool _isKnownChannel(String value) => _parseChannel(value) != null;

  DeviceBinding _toDeviceBindingDomain(dynamic row) {
    return DeviceBinding(
      deviceId: row.deviceId as String,
      deviceName: row.deviceName as String,
      boundAt: row.boundAt as DateTime,
      isActive: row.isActive as bool,
    );
  }
}
