import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart' as db;
import '../../../core/database/app_database.dart'
    hide Waveform, WaveformKeyframe, DeviceBinding, FavoriteSlot, UsageLog;
import '../../../core/database/daos/controller_dao.dart';
import '../../../core/database/daos/user_dao.dart';
import '../../../core/devices/models/configuration_scope.dart';
import '../../../core/storage/user_database_write_coordinator.dart';
import '../../device/application/facts/device_profile_fact_catalog.dart';
import '../domain/models/device_binding.dart';
import '../domain/models/favorite_slot.dart';
import '../domain/models/favorite_slot_configuration_commit.dart';
import '../domain/models/official_waveform_change.dart';
import '../domain/models/usage_log.dart';
import '../domain/models/waveform.dart';
import '../domain/models/waveform_config_snapshot.dart';
import '../domain/services/favorite_slot_normalizer.dart';
import '../domain/services/favorite_slot_validator.dart';
import '../domain/services/waveform_content_validator.dart';
import '../domain/services/waveform_collection_validator.dart';
import '../domain/services/official_catalog_authority_resolver.dart';
import '../domain/services/waveform_strength_policy.dart';
import 'bundled_official_catalog_source.dart';
import 'components/favorite_slot_plan_applier.dart';
import 'controller_waveform_config_codec.dart';
import 'remote_waveform_config_normalizer.dart';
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
  final FavoriteSlotPlanApplier _favoriteSlotPlanApplier;
  final BundledOfficialCatalogSource _bundledCatalogSource;
  final ConfigurationScope _configurationScope;
  Future<void>? _initializeOfficialCatalogFuture;

  ControllerRepositoryImpl(
    ControllerDao dao,
    UserDao userDao, {
    UserDatabaseWriteCoordinator? writeCoordinator,
    BundledOfficialCatalogSource? bundledCatalogSource,
    ConfigurationScope configurationScope = ConfigurationScope.omaoOne,
  }) : _dao = ControllerDao.scoped(dao, configurationScope),
       _configurationScope = configurationScope,
       _userDao = userDao,
       _writeCoordinator = writeCoordinator,
       _bundledCatalogSource =
           bundledCatalogSource ?? const DefaultBundledOfficialCatalogSource(),
       _favoriteSlotPlanApplier = FavoriteSlotPlanApplier(
         ControllerDao.scoped(dao, configurationScope),
       );

  @override
  ConfigurationScope get configurationScope => _configurationScope;

  Future<T> _runWrite<T>(String operation, Future<T> Function() action) =>
      _writeCoordinator?.run(operation, action) ?? action();

  bool _supportsChannel(WaveformChannel channel) =>
      _configurationScope != ConfigurationScope.omaoMio ||
      channel == WaveformChannel.vibration;

  Iterable<WaveformChannel> get _supportedChannels =>
      WaveformChannel.values.where(_supportsChannel);

  void _requireSupportedChannel(WaveformChannel channel) {
    if (!_supportsChannel(channel)) {
      throw ArgumentError.value(
        channel,
        'channel',
        '${_configurationScope.storageCode} does not support this channel',
      );
    }
  }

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

  /// Legacy repository-level initializer retained for database migration and
  /// focused repository tests. Production initialization enters through
  /// ControllerCatalogInitializationCoordinator instead.
  Future<void> initializeOfficialCatalog() async {
    final inFlight = _initializeOfficialCatalogFuture;
    if (inFlight != null) return inFlight;

    final future = () async {
      // Asset I/O must stay outside the user-database write queue. Register
      // this future before awaiting it, so later configuration writes can
      // await the catalog initialization rather than snapshot an empty DB.
      final bundled = await _bundledCatalogSource.read();
      await _runWrite(
        'controller.catalog.initialize',
        () => _initializeOfficialCatalogInternal(bundled),
      );
    }();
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
  Future<void> resetWaveformConfigurationToOfficialDefaults() async {
    final bundled = await _bundledCatalogSource.read();
    return _runWrite(
      'controller.config.reset-to-official-defaults',
      () => _dao.runInTransaction(() async {
        await _dao.clearWaveformConfigurationInTransaction();
        for (final waveform in bundled.catalog.where(
          (waveform) => _supportsChannel(waveform.channel),
        )) {
          await _saveWaveformUncheckedInTransaction(waveform);
        }
        await _writeBundledCatalogStateInTransaction(bundled);
        final waveforms = _mapValidWaveforms(await _dao.getAllWaveforms());
        for (final channel in _supportedChannels) {
          await _ensureDefaultFavoriteSlots(
            channel: channel,
            waveforms: waveforms,
            existingSlots: const [],
            orderedKeys: bundled.defaultWaveformKeysByChannel[channel]!,
          );
        }
      }),
    );
  }

  Future<void> _initializeOfficialCatalogInternal(
    BundledOfficialCatalogSnapshot bundled,
  ) async {
    final catalogState = await _dao.getOfficialCatalogState();
    await _dao.runInTransaction(() async {
      // A bundled official key has a fixed channel identity. Historical
      // databases can contain a row with a valid key stored under the other
      // channel; keeping it would make reseeding the missing channel collide
      // with the unique key. Remove that corrupt official row and its slots
      // before rebuilding the affected channels from the bundled catalog.
      await _removeCrossChannelOfficialWaveformsInTransaction(bundled);

      // This legacy repository initializer remains a full bundled-catalog
      // reconciliation path for focused tests and migration follow-up. The
      // production page uses ControllerCatalogInitializationCoordinator.
      var allWaveforms = _mapValidWaveforms(await _dao.getAllWaveforms());
      await _applyOfficialCatalogChangesInTransaction(
        bundled.catalog
            .where((waveform) => _supportsChannel(waveform.channel))
            .map(OfficialWaveformChange.upsert)
            .toList(growable: false),
      );
      if (catalogState == null ||
          catalogState.catalogRevision != bundled.catalogRevision ||
          catalogState.catalogHash != bundled.catalogHash) {
        await _writeBundledCatalogStateInTransaction(bundled);
      }

      allWaveforms = _mapValidWaveforms(await _dao.getAllWaveforms());
      final allSlots = await _dao.getAllFavoriteSlots();
      for (final channel in _supportedChannels) {
        await _ensureDefaultFavoriteSlots(
          channel: channel,
          waveforms: allWaveforms,
          existingSlots: allSlots,
          orderedKeys: bundled.defaultWaveformKeysByChannel[channel]!,
        );
      }
    });
    await _dao.deduplicateCustomWaveformsAndEnsureNameIndex();
  }

  Future<void> _removeCrossChannelOfficialWaveformsInTransaction(
    BundledOfficialCatalogSnapshot bundled,
  ) async {
    final expectedChannelByKey = <String, WaveformChannel>{
      for (final waveform in bundled.catalog)
        waveform.officialKey!: waveform.channel,
    };
    final rows = await _dao.getAllWaveforms();
    for (final row in rows) {
      final waveform = row.waveform;
      if (waveform.kind != WaveformKind.official.name) continue;
      final expectedChannel = expectedChannelByKey[waveform.officialKey];
      if (expectedChannel == null || waveform.channel == expectedChannel.name) {
        continue;
      }
      await _dao.deleteWaveformInTransaction(waveform.id);
    }
  }

  Future<void> _writeBundledCatalogStateInTransaction(
    BundledOfficialCatalogSnapshot bundled,
  ) => _dao.upsertOfficialCatalogState(
    OfficialCatalogStateCompanion.insert(
      source: const Value('bundled'),
      catalogRevision: Value(bundled.catalogRevision),
      catalogHash: Value(bundled.catalogHash),
      lastSuccessfulRefreshAt: Value(DateTime.now()),
    ),
  );

  // --- 波形 CRUD ---

  @override
  Future<List<Waveform>> getAllWaveforms() async {
    final rows = await _dao.getAllWaveforms();
    return _mapValidWaveforms(rows);
  }

  @override
  Future<List<Waveform>> getWaveformsByChannel(WaveformChannel channel) async {
    if (!_supportsChannel(channel)) return const [];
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
    _requireSupportedChannel(waveform.channel);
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
    final persistedContentRevision =
        persistedKind == WaveformKind.official
            ? (waveform.contentRevision ?? 0)
            : null;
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
          waveformKey: _newWaveformKey(waveform),
          name: waveform.name,
          channel: waveform.channel.name,
          durationMs: Value(waveform.durationMs),
          signalIntervalMs: Value(waveform.signalIntervalMs),
          signalDelayMs: Value(waveform.signalDelayMs),
          kind: Value(persistedKind.name),
          officialKey: Value(waveform.officialKey),
          contentRevision: Value(persistedContentRevision),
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

    final existing = await _dao.getWaveformById(waveform.id);
    if (existing == null) {
      throw StateError('Cannot update a waveform that does not exist');
    }

    await _dao.updateWaveform(
      WaveformsCompanion(
        id: Value(waveform.id),
        waveformKey: Value(existing.waveform.waveformKey),
        name: Value(waveform.name),
        channel: Value(waveform.channel.name),
        durationMs: Value(waveform.durationMs),
        signalIntervalMs: Value(waveform.signalIntervalMs),
        signalDelayMs: Value(waveform.signalDelayMs),
        kind: Value(persistedKind.name),
        officialKey: Value(waveform.officialKey),
        contentRevision: Value(persistedContentRevision),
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
  Future<CustomWaveformConfigurationCommitResult>
  commitCustomWaveformConfiguration(Waveform waveform) => _runWrite(
    'controller.waveform.commit-custom-configuration',
    () => _dao.runInTransaction(() async {
      final candidate = await _validateCustomWaveformForCommitInTransaction(
        waveform,
      );
      final slots = await _dao.getFavoriteSlotsByChannel(
        candidate.channel.name,
      );
      final wasReferenced =
          candidate.id > 0 &&
          slots.any((slot) => slot.waveformId == candidate.id);
      final beforeSnapshot =
          wasReferenced
              ? await _localChannelConfigSnapshotInTransaction(
                candidate.channel,
              )
              : null;
      final waveformId = await _saveWaveformUncheckedInTransaction(candidate);
      final changedChannels = <WaveformChannel>{};
      if (wasReferenced) {
        final afterSnapshot = await _localChannelConfigSnapshotInTransaction(
          candidate.channel,
        );
        if (afterSnapshot.hash != beforeSnapshot!.hash) {
          await _recordLocalConfigurationChangeInTransaction(candidate.channel);
          changedChannels.add(candidate.channel);
        }
      }
      return CustomWaveformConfigurationCommitResult(
        waveformId: waveformId,
        changedConfigurationChannels: changedChannels,
      );
    }),
  );

  @override
  Future<CustomWaveformConfigurationCommitResult>
  deleteCustomWaveformConfiguration(Waveform waveform) => _runWrite(
    'controller.waveform.delete-custom-configuration',
    () => _dao.runInTransaction(() async {
      final existingRow = await _dao.getWaveformById(waveform.id);
      final existing =
          existingRow == null ? null : _toWaveformDomainIfValid(existingRow);
      if (existing == null ||
          existing.effectiveKind != WaveformKind.custom ||
          (waveform.waveformKey.isNotEmpty &&
              waveform.waveformKey != existing.waveformKey)) {
        throw const CustomWaveformConfigurationRejected(
          CustomWaveformConfigurationRejection.targetMissingOrChanged,
        );
      }

      final currentSlots = (await _dao.getFavoriteSlotsByChannel(
        existing.channel.name,
      )).map(_mapFavoriteSlot).toList(growable: false);
      final changedChannels = <WaveformChannel>{};
      if (currentSlots.any((slot) => slot.waveformId == existing.id)) {
        final plan = await _buildDeleteWaveformSlotPlanInTransaction(
          waveform: existing,
          currentSlots: currentSlots,
        );
        await _favoriteSlotPlanApplier.applyInTransaction(plan);
        changedChannels.add(existing.channel);
      }

      await _dao.deleteWaveformInTransaction(existing.id);
      for (final channel in changedChannels) {
        await _recordLocalConfigurationChangeInTransaction(channel);
      }
      return CustomWaveformConfigurationCommitResult(
        waveformId: existing.id,
        changedConfigurationChannels: changedChannels,
      );
    }),
  );

  Future<Waveform> _validateCustomWaveformForCommitInTransaction(
    Waveform requested,
  ) async {
    if (requested.effectiveKind != WaveformKind.custom) {
      throw const CustomWaveformConfigurationRejected(
        CustomWaveformConfigurationRejection.invalidContent,
      );
    }
    final existingRow =
        requested.id == 0 ? null : await _dao.getWaveformById(requested.id);
    final existing =
        existingRow == null ? null : _toWaveformDomainIfValid(existingRow);
    if (requested.id > 0 &&
        (existing == null ||
            existing.effectiveKind != WaveformKind.custom ||
            existing.channel != requested.channel ||
            (requested.waveformKey.isNotEmpty &&
                requested.waveformKey != existing.waveformKey))) {
      throw const CustomWaveformConfigurationRejected(
        CustomWaveformConfigurationRejection.targetMissingOrChanged,
      );
    }

    final candidate = requested.copyWith(
      waveformKey:
          existing?.waveformKey ??
          (requested.waveformKey.trim().isEmpty
              ? _newCustomWaveformKey()
              : requested.waveformKey.trim()),
      name: requested.name.trim(),
      kind: WaveformKind.custom,
      officialKey: null,
      isBuiltIn: false,
    );
    const contentValidator = WaveformContentValidator();
    final content = contentValidator.validate(
      WaveformContentValidationRequest(
        candidate: candidate,
        context:
            existing == null
                ? WaveformContentValidationContext.draftCreate
                : WaveformContentValidationContext.draftUpdate,
        expectedKind: WaveformKind.custom,
      ),
    );
    if (!content.isValid) {
      throw const CustomWaveformConfigurationRejected(
        CustomWaveformConfigurationRejection.invalidContent,
      );
    }

    final peers = await _validatedWaveformsForCollectionInTransaction(
      candidate.channel,
    );
    final collection = const WaveformCollectionValidator().validate(
      WaveformCollectionValidationRequest(
        candidate: ValidatedWaveformCandidate(
          waveform: candidate,
          contentValidation: content,
        ),
        channelWaveforms: peers,
        operation:
            existing == null
                ? WaveformCollectionValidationOperation.create
                : WaveformCollectionValidationOperation.update,
        selfId: existing?.id,
        customLimit: existing == null ? 18 : null,
      ),
    );
    if (!collection.isValid) {
      throw const CustomWaveformConfigurationRejected(
        CustomWaveformConfigurationRejection.invalidCollection,
      );
    }
    return candidate.copyWith(name: content.normalizedName);
  }

  Future<List<ValidatedWaveformCandidate>>
  _validatedWaveformsForCollectionInTransaction(WaveformChannel channel) async {
    const contentValidator = WaveformContentValidator();
    final candidates = <ValidatedWaveformCandidate>[];
    for (final waveform in _mapValidWaveforms(
      await _dao.getWaveformsByChannel(channel.name),
    )) {
      final content = contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: waveform,
          context: _favoriteSlotContentValidationContextFor(waveform),
          expectedKind: waveform.effectiveKind,
        ),
      );
      if (content.isValid) {
        candidates.add(
          ValidatedWaveformCandidate(
            waveform: waveform,
            contentValidation: content,
          ),
        );
      }
    }
    return candidates;
  }

  Future<FavoriteSlotPlan> _buildDeleteWaveformSlotPlanInTransaction({
    required Waveform waveform,
    required List<FavoriteSlot> currentSlots,
  }) async {
    const contentValidator = WaveformContentValidator();
    final eligibleWaveforms = <FavoriteSlotEligibleWaveform>[];
    for (final candidate in _mapValidWaveforms(
      await _dao.getWaveformsByChannel(waveform.channel.name),
    )) {
      if (candidate.id == waveform.id) continue;
      final content = contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: candidate,
          context: _favoriteSlotContentValidationContextFor(candidate),
          expectedKind: candidate.effectiveKind,
        ),
      );
      if (!content.isEligibleForFavoriteSlot) continue;
      eligibleWaveforms.add(
        FavoriteSlotEligibleWaveform(
          id: candidate.id,
          waveformKey: candidate.waveformKey,
          channel: candidate.channel,
        ),
      );
    }
    final plan = const FavoriteSlotNormalizer().plan(
      FavoriteSlotReconciliationRequest(
        channel: waveform.channel,
        eligibleWaveforms: eligibleWaveforms,
        candidateSlots: currentSlots,
        invalidatedWaveformIds: [waveform.id],
        emptyResolution: const FavoriteSlotFailWhenEmpty(),
      ),
    );
    if (plan.outcome != FavoriteSlotPlanOutcome.applied) {
      throw const CustomWaveformConfigurationRejected(
        CustomWaveformConfigurationRejection.minimumFavoriteSlotUnresolved,
      );
    }
    final validation = const FavoriteSlotValidator().validatePlan(
      FavoriteSlotPlanValidationRequest(
        plan: plan,
        eligibleWaveforms: eligibleWaveforms,
        pageCount: ControllerWaveformConfigCodec.totalPages,
        slotsPerPage: ControllerWaveformConfigCodec.slotsPerPage,
      ),
    );
    if (!validation.isValid) {
      throw const CustomWaveformConfigurationRejected(
        CustomWaveformConfigurationRejection.minimumFavoriteSlotUnresolved,
      );
    }
    return plan;
  }

  Future<void> _recordLocalConfigurationChangeInTransaction(
    WaveformChannel channel,
  ) async {
    final snapshot = await _localChannelConfigSnapshotInTransaction(channel);
    final state = await _dao.getWaveformConfigSyncState(channel.name);
    final revision = (state?.localRevision ?? 0) + 1;
    await _dao.upsertWaveformConfigSyncState(
      db.WaveformConfigSyncStatesCompanion(
        channel: Value(channel.name),
        localRevision: Value(revision),
        pendingLocalUploadSnapshot: Value(snapshot.canonicalJson),
        pendingLocalUploadHash: Value(snapshot.hash),
        pendingLocalUploadRevision: Value(revision),
        pendingRemoteHash: const Value(null),
        pendingRemoteSnapshot: const Value(null),
        pendingRemoteFetchedAt: const Value(null),
        pendingNeedsReconciliation: const Value(false),
        lastSyncError: const Value(null),
      ),
    );
  }

  @override
  Future<void> applyOfficialCatalogChanges(
    List<OfficialWaveformChange> changes,
  ) {
    for (final change in changes) {
      final waveform = change.waveform;
      if (waveform != null) _requireSupportedChannel(waveform.channel);
    }
    return _runWrite(
      'controller.catalog.apply-changes',
      () => _dao.runInTransaction(
        () => _applyOfficialCatalogChangesInTransaction(changes),
      ),
    );
  }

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
          final persisted =
              existing == null ? null : _toWaveformDomainIfValid(existing);
          if (persisted != null &&
              _sameOfficialWaveformContent(persisted, incoming)) {
            continue;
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

  bool _sameOfficialWaveformContent(Waveform persisted, Waveform incoming) =>
      persisted.waveformKey == incoming.waveformKey &&
      persisted.name == incoming.name &&
      persisted.channel == incoming.channel &&
      persisted.durationMs == incoming.durationMs &&
      persisted.signalIntervalMs == incoming.signalIntervalMs &&
      persisted.signalDelayMs == incoming.signalDelayMs &&
      persisted.effectiveKind == WaveformKind.official &&
      incoming.effectiveKind == WaveformKind.official &&
      persisted.officialKey == incoming.officialKey &&
      persisted.contentRevision == incoming.contentRevision &&
      persisted.isBuiltIn &&
      incoming.isBuiltIn &&
      _sameKeyframes(persisted.keyframes, incoming.keyframes);

  bool _sameKeyframes(
    List<WaveformKeyframe> left,
    List<WaveformKeyframe> right,
  ) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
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
    if (_configurationScope == ConfigurationScope.omaoMio) {
      return rows
          .where((row) => row.channel == WaveformChannel.vibration.name)
          .map(_mapFavoriteSlot)
          .toList(growable: false);
    }
    return rows.map(_mapFavoriteSlotIfValid).nonNulls.toList();
  }

  @override
  Future<List<FavoriteSlot>> getFavoriteSlotsByChannel(
    WaveformChannel channel,
  ) async {
    if (!_supportsChannel(channel)) return const [];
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
  Future<void> setFavoriteSlot(FavoriteSlot slot) =>
      _runWrite('controller.slot.set', () {
        _requireSupportedChannel(slot.channel);
        return _dao.runInTransaction(() async {
          final existingSlots = await _dao.getAllFavoriteSlots();
          final usedElsewhere = existingSlots.any(
            (existing) =>
                existing.waveformId == slot.waveformId &&
                (existing.channel != slot.channel.name ||
                    existing.page != slot.page ||
                    existing.slotIndex != slot.index),
          );
          if (usedElsewhere) {
            throw StateError('A waveform can only occupy one favorite slot');
          }
          final channelSlots =
              (await _dao.getFavoriteSlotsByChannel(
                slot.channel.name,
              )).map(_mapFavoriteSlot).toList();
          final replacement = [
            for (final existing in channelSlots)
              if (existing.page != slot.page || existing.index != slot.index)
                existing,
            slot,
          ];
          await _replaceFavoriteSlotsForChannelInTransaction(
            slot.channel,
            replacement,
          );
        });
      });

  @override
  Future<void> removeFavoriteSlot({
    required WaveformChannel channel,
    required int page,
    required int index,
  }) => _runWrite('controller.slot.remove', () {
    _requireSupportedChannel(channel);
    return _dao.runInTransaction(() async {
      final existing =
          (await _dao.getFavoriteSlotsByChannel(
            channel.name,
          )).map(_mapFavoriteSlot).toList();
      final remaining = [
        for (final slot in existing)
          if (slot.page != page || slot.index != index) slot,
      ];
      final pageSlots =
          remaining.where((slot) => slot.page == page).toList()
            ..sort((a, b) => a.index.compareTo(b.index));
      final reindexedPage = [
        for (var slotIndex = 0; slotIndex < pageSlots.length; slotIndex++)
          FavoriteSlot(
            channel: channel,
            page: page,
            index: slotIndex,
            waveformId: pageSlots[slotIndex].waveformId,
          ),
      ];
      await _replaceFavoriteSlotsForChannelInTransaction(channel, [
        for (final slot in remaining)
          if (slot.page != page) slot,
        ...reindexedPage,
      ]);
    });
  });

  @override
  Future<void> reorderFavoriteSlotsOnPage(
    WaveformChannel channel,
    int page,
    List<FavoriteSlot> slots,
  ) => _runWrite('controller.slot.reorder-page', () {
    _requireSupportedChannel(channel);
    return _dao.runInTransaction(() async {
      final existing =
          (await _dao.getFavoriteSlotsByChannel(
            channel.name,
          )).map(_mapFavoriteSlot).toList();
      await _replaceFavoriteSlotsForChannelInTransaction(channel, [
        for (final slot in existing)
          if (slot.page != page) slot,
        for (final slot in slots)
          FavoriteSlot(
            channel: channel,
            page: page,
            index: slot.index,
            waveformId: slot.waveformId,
          ),
      ]);
    });
  });

  @override
  Future<void> replaceFavoriteSlotsForChannel(
    WaveformChannel channel,
    List<FavoriteSlot> slots,
  ) => _runWrite('controller.slot.replace-channel', () {
    _requireSupportedChannel(channel);
    return _dao.runInTransaction(
      () => _replaceFavoriteSlotsForChannelInTransaction(channel, slots),
    );
  });

  @override
  Future<void> replaceFavoriteSlotsForChannels(
    Map<WaveformChannel, List<FavoriteSlot>> slotsByChannel,
  ) => _runWrite('controller.slot.replace-channels', () {
    for (final channel in slotsByChannel.keys) {
      _requireSupportedChannel(channel);
    }
    return _dao.runInTransaction(() async {
      await _replaceFavoriteSlotsForChannelsInTransaction(slotsByChannel);
    });
  });

  @override
  Future<FavoriteSlotConfigurationCommitResult> commitFavoriteSlotConfiguration(
    FavoriteSlotConfigurationCommitRequest request,
  ) => _runWrite(
    'controller.config.commit-favorite-slots',
    () => _dao.runInTransaction(
      () => _commitFavoriteSlotConfigurationInTransaction(request),
    ),
  );

  Future<FavoriteSlotConfigurationCommitResult>
  _commitFavoriteSlotConfigurationInTransaction(
    FavoriteSlotConfigurationCommitRequest request,
  ) async {
    for (final channel in request.plansByChannel.keys) {
      _requireSupportedChannel(channel);
    }
    if (request.plansByChannel.isEmpty) {
      return FavoriteSlotConfigurationCommitResult(changedChannels: const []);
    }

    final allWaveforms = _mapValidWaveforms(await _dao.getAllWaveforms());
    final eligibleWaveforms = <FavoriteSlotEligibleWaveform>[];
    final eligibleIds = <int>{};
    const contentValidator = WaveformContentValidator();
    for (final waveform in allWaveforms) {
      final validation = contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: waveform,
          context: _favoriteSlotContentValidationContextFor(waveform),
          expectedKind: waveform.effectiveKind,
        ),
      );
      if (!validation.isEligibleForFavoriteSlot) continue;
      eligibleIds.add(waveform.id);
      eligibleWaveforms.add(
        FavoriteSlotEligibleWaveform(
          id: waveform.id,
          waveformKey: waveform.waveformKey,
          channel: waveform.channel,
        ),
      );
    }

    const normalizer = FavoriteSlotNormalizer();
    const slotValidator = FavoriteSlotValidator();
    final normalizedPlans = <WaveformChannel, FavoriteSlotPlan>{};
    for (final entry in request.plansByChannel.entries) {
      final requestedPlan = entry.value;
      if (requestedPlan.channel != entry.key ||
          requestedPlan.outcome != FavoriteSlotPlanOutcome.applied) {
        throw StateError('Only applied plans may be committed.');
      }
      if (requestedPlan.slots.any(
        (slot) => !eligibleIds.contains(slot.waveformId),
      )) {
        throw StateError(
          'Favorite-slot draft references an unavailable waveform.',
        );
      }
      final normalized = normalizer.plan(
        FavoriteSlotReconciliationRequest(
          channel: entry.key,
          eligibleWaveforms: eligibleWaveforms.where(
            (waveform) => waveform.channel == entry.key,
          ),
          candidateSlots: requestedPlan.slots,
          emptyResolution: const FavoriteSlotFailWhenEmpty(),
        ),
      );
      if (normalized.outcome != FavoriteSlotPlanOutcome.applied) {
        throw StateError('Favorite-slot plan could not be normalized.');
      }
      final validation = slotValidator.validatePlan(
        FavoriteSlotPlanValidationRequest(
          plan: normalized,
          eligibleWaveforms: eligibleWaveforms,
          pageCount: ControllerWaveformConfigCodec.totalPages,
          slotsPerPage: ControllerWaveformConfigCodec.slotsPerPage,
        ),
      );
      if (!validation.isValid) {
        throw StateError('Favorite-slot plan failed final validation.');
      }
      normalizedPlans[entry.key] = normalized;
    }

    final currentByChannel = <WaveformChannel, List<FavoriteSlot>>{
      for (final channel in WaveformChannel.values)
        channel:
            (await _dao.getFavoriteSlotsByChannel(
              channel.name,
            )).map(_mapFavoriteSlot).toList(),
    };
    final finalSlots = <FavoriteSlot>[
      for (final channel in WaveformChannel.values)
        ...(normalizedPlans[channel]?.slots ?? currentByChannel[channel]!),
    ];
    final finalValidation = slotValidator.validate(
      FavoriteSlotValidationRequest(
        candidateSlots: finalSlots,
        eligibleWaveforms: eligibleWaveforms,
        pageCount: ControllerWaveformConfigCodec.totalPages,
        slotsPerPage: ControllerWaveformConfigCodec.slotsPerPage,
      ),
    );
    if (finalValidation.invalidCandidates.isNotEmpty) {
      throw StateError('Final favorite-slot configuration is invalid.');
    }

    final changedPlans = <FavoriteSlotPlan>[];
    for (final entry in normalizedPlans.entries) {
      if (!_sameFavoriteSlots(
        entry.value.slots,
        currentByChannel[entry.key]!,
      )) {
        changedPlans.add(entry.value);
      }
    }
    if (changedPlans.isEmpty) {
      return FavoriteSlotConfigurationCommitResult(changedChannels: const []);
    }

    await _favoriteSlotPlanApplier.applyAllInTransaction(changedPlans);
    for (final plan in changedPlans) {
      final snapshot = await _localChannelConfigSnapshotInTransaction(
        plan.channel,
      );
      final state = await _dao.getWaveformConfigSyncState(plan.channel.name);
      final revision = (state?.localRevision ?? 0) + 1;
      await _dao.upsertWaveformConfigSyncState(
        db.WaveformConfigSyncStatesCompanion(
          channel: Value(plan.channel.name),
          localRevision: Value(revision),
          pendingLocalUploadSnapshot: Value(snapshot.canonicalJson),
          pendingLocalUploadHash: Value(snapshot.hash),
          pendingLocalUploadRevision: Value(revision),
          pendingRemoteHash: const Value(null),
          pendingRemoteSnapshot: const Value(null),
          pendingRemoteFetchedAt: const Value(null),
          pendingNeedsReconciliation: const Value(false),
          lastSyncError: const Value(null),
        ),
      );
    }
    return FavoriteSlotConfigurationCommitResult(
      changedChannels: changedPlans.map((plan) => plan.channel),
    );
  }

  Future<WaveformConfigSnapshot> _localChannelConfigSnapshotInTransaction(
    WaveformChannel channel,
  ) async {
    final slots =
        (await _dao.getFavoriteSlotsByChannel(
          channel.name,
        )).map(_mapFavoriteSlot).toList();
    final waveforms = _mapValidWaveforms(
      await _dao.getWaveformsByChannel(channel.name),
    );
    return ControllerWaveformConfigCodec.snapshotFromLocal(
      channel,
      slots,
      waveforms,
    );
  }

  bool _sameFavoriteSlots(
    Iterable<FavoriteSlot> left,
    Iterable<FavoriteSlot> right,
  ) {
    final sortedLeft = _sortFavoriteSlots(left);
    final sortedRight = _sortFavoriteSlots(right);
    if (sortedLeft.length != sortedRight.length) return false;
    for (var index = 0; index < sortedLeft.length; index++) {
      if (sortedLeft[index] != sortedRight[index]) return false;
    }
    return true;
  }

  List<FavoriteSlot> _sortFavoriteSlots(Iterable<FavoriteSlot> slots) {
    final sorted = slots.toList();
    sorted.sort((left, right) {
      final channel = left.channel.index.compareTo(right.channel.index);
      if (channel != 0) return channel;
      final page = left.page.compareTo(right.page);
      return page != 0 ? page : left.index.compareTo(right.index);
    });
    return sorted;
  }

  Future<void> _replaceFavoriteSlotsForChannelInTransaction(
    WaveformChannel channel,
    List<FavoriteSlot> slots,
  ) => _replaceFavoriteSlotsForChannelsInTransaction({channel: slots});

  /// Normal editing persists an already-selected slot layout through the same
  /// plan executor used by repair. This method must be called while the
  /// repository-owned write transaction is active.
  Future<void> _replaceFavoriteSlotsForChannelsInTransaction(
    Map<WaveformChannel, List<FavoriteSlot>> slotsByChannel,
  ) async {
    final plans = <FavoriteSlotPlan>[
      for (final channel in WaveformChannel.values)
        if (slotsByChannel[channel] case final slots?)
          FavoriteSlotPlan(
            channel: channel,
            slots: slots,
            outcome: FavoriteSlotPlanOutcome.applied,
          ),
    ];
    _requireDistinctFavoriteWaveforms(plans.expand((plan) => plan.slots));
    await _favoriteSlotPlanApplier.applyAllInTransaction(plans);
  }

  void _requireDistinctFavoriteWaveforms(Iterable<FavoriteSlot> slots) {
    final waveformIds = slots.map((slot) => slot.waveformId).toList();
    if (waveformIds.toSet().length != waveformIds.length) {
      throw ArgumentError('A waveform can only occupy one favorite slot');
    }
  }

  @override
  Future<bool> syncChannelConfigFromRemoteResponse(
    WaveformChannel channel,
    Map<String, dynamic> response,
  ) async {
    _requireSupportedChannel(channel);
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

    await _replaceFavoriteSlotsForChannelInTransaction(channel, favoriteSlots);
    return true;
  }

  @override
  Future<void> ensureLocalChannelConfig(WaveformChannel channel) =>
      _runWrite('controller.config.ensure-local', () {
        _requireSupportedChannel(channel);
        return _dao.runInTransaction(
          () => _ensureLocalChannelConfigInTransaction(channel),
        );
      });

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
    // Compatibility path for an old remote-sync helper. Current production
    // initialization and reset pass the JSON-configured default key layout.
    await _seedDefaultFavoriteSlotsForChannel(
      channel,
      channelWaveforms,
      channelWaveforms
          .where(
            (waveform) =>
                waveform.effectiveKind == WaveformKind.official &&
                waveform.officialKey != null,
          )
          .map((waveform) => waveform.officialKey!)
          .toList(growable: false),
    );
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
    final officialKeysByWaveformKey = {
      for (final waveform in waveforms)
        if (waveform.effectiveKind == WaveformKind.official &&
            waveform.officialKey != null)
          waveform.waveformKey: waveform.officialKey!,
    };
    final officialKeysByName = {
      for (final waveform in waveforms)
        if (waveform.effectiveKind == WaveformKind.official &&
            waveform.officialKey != null)
          waveform.name.trim(): waveform.officialKey!,
    };
    final normalized = const RemoteWaveformConfigNormalizer().normalize(
      RemoteWaveformConfigNormalizationRequest(
        channel: channel,
        slots: slots,
        officialKeysByWaveformKey: officialKeysByWaveformKey,
        officialKeysByName: officialKeysByName,
      ),
    );
    return switch (normalized) {
      ValidRemoteWaveformConfigNormalization(:final snapshot) => snapshot,
      InvalidRemoteWaveformConfigNormalization() => null,
    };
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
  ) async {
    final initialization = _initializeOfficialCatalogFuture;
    if (initialization != null) await initialization;
    return _runWrite('controller.config.enqueue-local-upload', () async {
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
      return PendingWaveformConfigUpload(
        snapshot: snapshot,
        revision: revision,
      );
    });
  }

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
    if (!_supportsChannel(snapshot.channel)) return false;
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
      if (!_supportsChannel(channel) ||
          expectedLocal.channel != channel ||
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

      await _dao.deduplicateCustomWaveformsAndEnsureNameIndexInTransaction();
      final existing = _mapValidWaveforms(
        await _dao.getWaveformsByChannel(channel.name),
      );
      final officialByKey = <String, Waveform>{
        for (final waveform in existing)
          if (waveform.effectiveKind == WaveformKind.official &&
              waveform.officialKey != null)
            waveform.officialKey!: waveform,
      };
      final customWaveforms = existing
          .where((waveform) => waveform.effectiveKind == WaveformKind.custom)
          .toList(growable: false);
      final customByName = <String, Waveform>{
        for (final waveform in customWaveforms) waveform.name.trim(): waveform,
      };
      final customByKey = <String, Waveform>{
        for (final waveform in customWaveforms) waveform.waveformKey: waveform,
      };
      final existingByName = <String, Waveform>{
        for (final waveform in existing) waveform.name.trim(): waveform,
      };

      // Validate the complete snapshot before the first write. Unknown official
      // identities, ambiguous custom names, and invalid custom keys are
      // invalid remote data.
      final remoteCustomKeys = <String>{};
      final remoteCustomNames = <String>{};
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
          final normalizedCustomName = customName.trim();
          if (!remoteCustomNames.add(normalizedCustomName)) {
            throw StateError(
              'Remote custom waveform name is repeated in one channel: '
              '$normalizedCustomName',
            );
          }
          if (slot.waveformKey != null && slot.waveformKey!.isEmpty) {
            return WaveformConfigCloudApplyOutcome.invalid;
          }
          final occupied = existingByName[normalizedCustomName];
          if (occupied != null &&
              occupied.effectiveKind != WaveformKind.custom) {
            return WaveformConfigCloudApplyOutcome.invalid;
          }
          final waveformKey = slot.waveformKey;
          if (waveformKey != null) {
            if (!waveformKey.startsWith('custom:')) {
              throw StateError(
                'Remote custom waveform key has invalid namespace: $waveformKey',
              );
            }
            if (!remoteCustomKeys.add(waveformKey)) {
              throw StateError(
                'Remote custom waveform key is repeated in one channel: $waveformKey',
              );
            }
            final keyedWaveform = await _dao.getWaveformByKey(waveformKey);
            if (keyedWaveform != null &&
                keyedWaveform.waveform.channel != channel.name) {
              throw StateError(
                'Remote custom waveform key belongs to another channel: $waveformKey',
              );
            }
            if (keyedWaveform != null &&
                keyedWaveform.waveform.kind != WaveformKind.custom.name) {
              throw StateError(
                'Remote custom waveform key belongs to a non-custom waveform: $waveformKey',
              );
            }
          }
        }
      }

      if (remoteCustomKeys.isNotEmpty) {
        // In key mode, identity wins over the current name. First discard a
        // same-name local custom only when its key is absent from the whole
        // remote snapshot. A key that reappears elsewhere is a rename/move,
        // not an obsolete waveform.
        final obsoleteById = <int, Waveform>{};
        for (final slot in snapshot.slots) {
          final remoteKey = slot.waveformKey;
          final remoteName = slot.name?.trim();
          if (remoteKey == null || remoteName == null) continue;
          final sameName = customByName[remoteName];
          if (sameName != null &&
              sameName.waveformKey != remoteKey &&
              !remoteCustomKeys.contains(sameName.waveformKey)) {
            obsoleteById[sameName.id] = sameName;
          }
        }
        for (final waveform in obsoleteById.values) {
          await _dao.deleteWaveformInTransaction(waveform.id);
          customByKey.remove(waveform.waveformKey);
          customByName.remove(waveform.name.trim());
        }

        // All existing identities that occur in the remote response may be
        // renamed, including a name swap. Give them unique temporary names
        // first so the partial unique custom-name index never observes an
        // invalid intermediate state. The final names are written below.
        final occupiedNames = <String>{
          ...customByName.keys,
          for (final slot in snapshot.slots)
            if (slot.name != null) slot.name!.trim(),
        };
        var temporaryNameIndex = 0;
        String nextTemporaryName() {
          while (true) {
            final candidate = '\u0000omao-remote-sync-${temporaryNameIndex++}';
            if (occupiedNames.add(candidate)) return candidate;
          }
        }

        for (final waveform in customByKey.values
            .where(
              (waveform) => remoteCustomKeys.contains(waveform.waveformKey),
            )
            .toList(growable: false)) {
          customByName.remove(waveform.name.trim());
          await _renameCustomWaveformInTransaction(
            waveform,
            nextTemporaryName(),
          );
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
        final remoteKey = slot.waveformKey;
        final sameKey = remoteKey == null ? null : customByKey[remoteKey];
        final sameName = customByName[customName.trim()];
        if (remoteKey != null &&
            sameKey == null &&
            sameName != null &&
            sameName.waveformKey != remoteKey) {
          await _dao.deleteWaveformInTransaction(sameName.id);
          customByName.remove(customName.trim());
        }
        final waveformId = await _upsertRemoteCustomWaveformInTransaction(
          channel: channel,
          name: customName.trim(),
          sliderValues: slot.sliderValues,
          waveformKey: remoteKey,
          existing: sameKey ?? (remoteKey == null ? sameName : null),
        );
        customByName[customName.trim()] = Waveform(
          id: waveformId,
          waveformKey: remoteKey ?? sameName?.waveformKey ?? '',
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
    required String? waveformKey,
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
            waveformKey: waveformKey ?? _newCustomWaveformKey(),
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
          waveformKey: Value(existing.waveformKey),
          name: Value(name),
          channel: Value(channel.name),
          durationMs: Value(durationMs),
          signalIntervalMs: const Value(200),
          signalDelayMs: const Value(0),
          kind: const Value('custom'),
          officialKey: const Value(null),
          contentRevision: const Value(null),
          isBuiltIn: const Value(false),
          createdAt: Value(existing.createdAt ?? now),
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

  Future<void> _renameCustomWaveformInTransaction(
    Waveform waveform,
    String name,
  ) => _dao.updateWaveform(
    WaveformsCompanion(
      id: Value(waveform.id),
      waveformKey: Value(waveform.waveformKey),
      name: Value(name),
      channel: Value(waveform.channel.name),
      durationMs: Value(waveform.durationMs),
      signalIntervalMs: Value(waveform.signalIntervalMs),
      signalDelayMs: Value(waveform.signalDelayMs),
      kind: Value(waveform.kind.name),
      officialKey: Value(waveform.officialKey),
      contentRevision: Value(waveform.contentRevision),
      isBuiltIn: Value(waveform.isBuiltIn),
      createdAt: Value(waveform.createdAt ?? DateTime.now()),
    ),
  );

  // --- 设备绑定 ---

  @override
  Future<DeviceBinding?> getActiveDeviceBinding() async {
    final row = await _userDao.getActiveDeviceBinding();
    return row != null ? _toDeviceBindingDomain(row) : null;
  }

  @override
  Future<DeviceBinding?> getDeviceBinding(String logicalDeviceId) async {
    final row = await _userDao.getDeviceBinding(logicalDeviceId);
    return row != null ? _toDeviceBindingDomain(row) : null;
  }

  @override
  Future<List<DeviceBinding>> getActiveDeviceBindings() async {
    final rows = await _userDao.getActiveDeviceBindings();
    return rows.map(_toDeviceBindingDomain).toList();
  }

  @override
  Future<List<DeviceBinding>> getLegacyDeviceBindings() async {
    final rows = await _userDao.getLegacyDeviceBindings();
    return rows.map(_toDeviceBindingDomain).toList();
  }

  @override
  Future<List<DeviceBinding>> getAllDeviceBindings() async {
    final rows = await _userDao.getAllDeviceBindings();
    return rows.map(_toDeviceBindingDomain).toList();
  }

  @override
  Future<BindingWriteReceipt> saveDeviceBinding(DeviceBinding binding) =>
      _runWrite('controller.device-binding.save', () async {
        final logicalDeviceId = binding.logicalDeviceId?.trim();
        final profileId = binding.profileId?.trim();
        if (logicalDeviceId == null || logicalDeviceId.isEmpty) {
          throw ArgumentError.value(
            binding.logicalDeviceId,
            'binding.logicalDeviceId',
            'Resolved bindings require a logical device id',
          );
        }
        if (profileId == null || profileId.isEmpty) {
          throw ArgumentError.value(
            binding.profileId,
            'binding.profileId',
            'Resolved bindings require a confirmed BLE profile id',
          );
        }
        final receipt = BindingWriteReceipt(
          logicalDeviceId: logicalDeviceId,
          writeToken: const Uuid().v4(),
        );
        await _userDao.runInTransaction(() async {
          const facts = DeviceProfileFactCatalog();
          final product =
              facts
                  .resolveBinding(profileId, binding.capabilityVersion)
                  ?.product;
          if (product != null) {
            final activeBindings = await _userDao.getActiveDeviceBindings();
            for (final activeBinding in activeBindings) {
              final activeProfileId = activeBinding.profileId;
              if (activeBinding.logicalDeviceId == logicalDeviceId ||
                  activeBinding.identityStatus != 'resolved' ||
                  activeProfileId == null ||
                  facts
                          .resolveBinding(
                            activeProfileId,
                            activeBinding.capabilityVersion,
                          )
                          ?.product !=
                      product) {
                continue;
              }
              // The product policy is one recoverable device per product.
              // Never touch a different product or an ambiguous legacy row.
              final activeLogicalDeviceId = activeBinding.logicalDeviceId;
              if (activeLogicalDeviceId != null) {
                await _userDao.deactivateBinding(activeLogicalDeviceId);
              }
            }
          }
          await _userDao.upsertResolvedDeviceBinding(
            DeviceBindingsCompanion.insert(
              deviceId: binding.deviceId,
              logicalDeviceId: Value(logicalDeviceId),
              platformDeviceId: Value(binding.platformDeviceId),
              serialNumber: Value(binding.serialNumber),
              profileId: Value(profileId),
              capabilityVersion: Value(binding.capabilityVersion),
              identityStatus: const Value('resolved'),
              writeToken: Value(receipt.writeToken),
              deviceName: binding.deviceName,
              boundAt: Value(binding.boundAt),
              isActive: const Value(true),
            ),
          );
        });
        return receipt;
      });

  @override
  Future<void> deactivateBinding(String logicalDeviceId) => _runWrite(
    'controller.device-binding.deactivate',
    () => _userDao.deactivateBinding(logicalDeviceId),
  );

  @override
  Future<void> deleteBinding(String logicalDeviceId) => _runWrite(
    'controller.device-binding.delete',
    () => _userDao.deleteBinding(logicalDeviceId),
  );

  @override
  Future<bool> deleteBindingIfWriteTokenMatches(
    String logicalDeviceId,
    String writeToken,
  ) => _runWrite(
    'controller.device-binding.delete-if-write-token-matches',
    () =>
        _userDao.deleteBindingIfWriteTokenMatches(logicalDeviceId, writeToken),
  );

  @override
  @Deprecated('Only account-storage teardown may clear all bindings.')
  Future<void> deactivateAllBindings() => _runWrite(
    'controller.device-binding.deactivate-all',
    _userDao.deactivateAllBindings,
  );

  Future<void> _ensureDefaultFavoriteSlots({
    required WaveformChannel channel,
    required List<Waveform> waveforms,
    required List<db.FavoriteSlot> existingSlots,
    required List<String> orderedKeys,
  }) async {
    final channelSlots =
        existingSlots.where((slot) => slot.channel == channel.name).toList();
    if (channelSlots.isNotEmpty) {
      return;
    }

    await _seedDefaultFavoriteSlotsForChannel(channel, waveforms, orderedKeys);
  }

  Future<void> _seedDefaultFavoriteSlotsForChannel(
    WaveformChannel channel, [
    List<Waveform>? allWaveforms,
    List<String>? orderedKeys,
  ]) async {
    final waveforms =
        allWaveforms ?? _mapValidWaveforms(await _dao.getAllWaveforms());
    final channelSlots = await _dao.getFavoriteSlotsByChannel(channel.name);
    if (channelSlots.isNotEmpty) {
      return;
    }

    if (orderedKeys == null) {
      throw ArgumentError.notNull('orderedKeys');
    }
    final orderedWaveforms = <Waveform>[];
    for (final key in orderedKeys) {
      for (final waveform in waveforms) {
        if (waveform.channel == channel && waveform.officialKey == key) {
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

  String _newCustomWaveformKey() => 'custom:${const Uuid().v4()}';

  String _newWaveformKey(Waveform waveform) {
    if (waveform.effectiveKind == WaveformKind.official) {
      final key = waveform.officialKey;
      if (key == null || key.isEmpty) {
        throw ArgumentError('Official waveforms require an official key');
      }
      return key;
    }
    final requestedKey = waveform.waveformKey.trim();
    return requestedKey.isEmpty ? _newCustomWaveformKey() : requestedKey;
  }

  WaveformContentValidationContext _favoriteSlotContentValidationContextFor(
    Waveform waveform,
  ) =>
      waveform.effectiveKind == WaveformKind.official
          ? WaveformContentValidationContext.authorityCandidate
          : WaveformContentValidationContext.persistedAudit;

  List<Waveform> _mapValidWaveforms(Iterable<WaveformWithKeyframes> rows) =>
      rows.map(_toWaveformDomainIfValid).nonNulls.toList();

  Waveform? _toWaveformDomainIfValid(WaveformWithKeyframes row) {
    final channel = _parseChannel(row.waveform.channel);
    final kind = _parseKind(row.waveform.kind);
    if (channel == null || kind == null || !_supportsChannel(channel)) {
      return null;
    }
    return Waveform(
      id: row.waveform.id,
      waveformKey: row.waveform.waveformKey,
      name: row.waveform.name,
      channel: channel,
      durationMs: row.waveform.durationMs,
      signalIntervalMs: row.waveform.signalIntervalMs,
      signalDelayMs: row.waveform.signalDelayMs,
      kind: kind,
      officialKey: row.waveform.officialKey,
      contentRevision: row.waveform.contentRevision,
      isBuiltIn: row.waveform.isBuiltIn,
      createdAt: row.waveform.createdAt,
      updatedAt: row.waveform.updatedAt,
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
      logicalDeviceId: row.logicalDeviceId as String?,
      platformDeviceId: row.platformDeviceId as String?,
      serialNumber: row.serialNumber as String?,
      profileId: row.profileId as String?,
      capabilityVersion: row.capabilityVersion as int?,
      deviceName: row.deviceName as String,
      boundAt: row.boundAt as DateTime,
      isActive: row.isActive as bool,
      identityStatus:
          row.identityStatus == 'resolved'
              ? DeviceBindingIdentityStatus.resolved
              : DeviceBindingIdentityStatus.legacy,
      writeToken: row.writeToken as String?,
    );
  }
}
