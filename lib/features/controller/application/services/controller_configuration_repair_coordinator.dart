import 'package:drift/drift.dart';

import '../../../../core/database/app_database.dart' as db;
import '../../../../core/database/app_database.dart'
    hide FavoriteSlot, Waveform, WaveformKeyframe;
import '../../../../core/database/daos/controller_dao.dart';
import '../../data/components/favorite_slot_plan_applier.dart';
import '../../data/components/waveform_table_component.dart';
import '../../domain/models/favorite_slot.dart';
import '../../domain/models/waveform.dart';
import '../../domain/services/favorite_slot_normalizer.dart';
import '../../domain/services/favorite_slot_validator.dart';
import '../../domain/services/custom_waveform_integrity_planner.dart';
import '../../domain/services/official_catalog_diff_planner.dart';
import '../../domain/services/official_catalog_snapshot_validator.dart';
import '../../domain/services/official_identity_classifier.dart';
import '../../domain/services/persisted_favorite_slot_row_auditor.dart';
import '../../domain/services/persisted_waveform_row_auditor.dart';

/// How an empty channel is handled after invalid favorite slots are removed.
enum ControllerConfigurationSlotPolicy {
  preserveIfPossible,
  ensureAuthorityDefaultsWhenEmpty,
  explicitResetToAuthorityDefaults,
  failWhenEmpty,
}

/// Selects whether repair preserves/reconciles the existing configuration or
/// replaces the complete controller configuration with the Authority.
enum ControllerConfigurationResetMode { none, rebuildAllToAuthorityDefaults }

/// Catalog-state metadata to persist after a successful Authority reconciliation.
class OfficialCatalogStateWrite {
  const OfficialCatalogStateWrite({
    required this.source,
    required this.catalogRevision,
    required this.catalogHash,
  });

  final String source;
  final int catalogRevision;
  final String catalogHash;
}

/// Input for one atomic controller-configuration repair.
///
/// [authority] is deliberately a [ValidOfficialCatalogSnapshot], so this
/// coordinator cannot accidentally reconcile against an unchecked catalog.
class ControllerConfigurationRepairRequest {
  ControllerConfigurationRepairRequest({
    required this.catalogReconciliation,
    required this.slotPolicy,
    required Set<WaveformChannel> targetChannels,
    this.authority,
    this.customIntegrityAudit = false,
    Map<WaveformChannel, List<String>> authorityDefaultWaveformKeysByChannel =
        const {},
    Map<String, String> legacyOfficialKeyAliases = const {},
    this.catalogState,
    this.resetMode = ControllerConfigurationResetMode.none,
    this.resetAuthorized = false,
  }) : targetChannels = Set.unmodifiable(targetChannels),
       authorityDefaultWaveformKeysByChannel =
           Map<WaveformChannel, List<String>>.unmodifiable({
             for (final entry in authorityDefaultWaveformKeysByChannel.entries)
               entry.key: List<String>.unmodifiable(entry.value),
           }),
       legacyOfficialKeyAliases = Map.unmodifiable(legacyOfficialKeyAliases) {
    if (targetChannels.isEmpty) {
      throw ArgumentError.value(
        targetChannels,
        'targetChannels',
        'must not be empty',
      );
    }
    if (catalogReconciliation && authority == null) {
      throw ArgumentError(
        'authority is required when catalogReconciliation is enabled',
      );
    }
    if (!catalogReconciliation && authority != null) {
      throw ArgumentError(
        'authority is only accepted for catalog reconciliation',
      );
    }
    if (slotPolicy ==
            ControllerConfigurationSlotPolicy
                .explicitResetToAuthorityDefaults &&
        !resetAuthorized) {
      throw ArgumentError('explicit reset requires resetAuthorized');
    }
    if (slotPolicy ==
            ControllerConfigurationSlotPolicy
                .explicitResetToAuthorityDefaults &&
        authority == null) {
      throw ArgumentError('explicit reset requires an Authority');
    }
    if (slotPolicy ==
            ControllerConfigurationSlotPolicy
                .ensureAuthorityDefaultsWhenEmpty &&
        authority == null) {
      throw ArgumentError('ensure usable slots requires an Authority');
    }
    if (catalogState != null && !catalogReconciliation) {
      throw ArgumentError('catalogState requires catalog reconciliation');
    }
    if (resetMode ==
        ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults) {
      if (!catalogReconciliation || authority == null) {
        throw ArgumentError('full reset requires an Authority reconciliation');
      }
      if (!resetAuthorized) {
        throw ArgumentError('full reset requires resetAuthorized');
      }
      if (slotPolicy !=
          ControllerConfigurationSlotPolicy.explicitResetToAuthorityDefaults) {
        throw ArgumentError(
          'full reset requires the explicit reset slot policy',
        );
      }
      if (!targetChannels.containsAll(WaveformChannel.values)) {
        throw ArgumentError('full reset must target every channel');
      }
      if (catalogState == null) {
        throw ArgumentError('full reset requires catalogState');
      }
    }
  }

  final bool catalogReconciliation;
  final ValidOfficialCatalogSnapshot? authority;
  final bool customIntegrityAudit;
  final ControllerConfigurationSlotPolicy slotPolicy;
  final Set<WaveformChannel> targetChannels;

  /// Ordered Authority defaults used only when a channel is empty after
  /// reconciliation under [ensureAuthorityDefaultsWhenEmpty].
  final Map<WaveformChannel, List<String>>
  authorityDefaultWaveformKeysByChannel;
  final Map<String, String> legacyOfficialKeyAliases;
  final OfficialCatalogStateWrite? catalogState;
  final ControllerConfigurationResetMode resetMode;
  final bool resetAuthorized;
}

/// Immutable result produced only after the surrounding database transaction
/// has committed successfully.
class ControllerConfigurationRepairSummary {
  ControllerConfigurationRepairSummary({
    required this.catalogPlan,
    required this.customIntegrityPlan,
    required Map<String, int> waveformIdsByKey,
    required Map<WaveformChannel, FavoriteSlotPlan> slotPlansByChannel,
    required Set<WaveformChannel> repairedChannels,
    required Set<WaveformChannel> usedAuthorityDefaultChannels,
    required this.catalogStateWritten,
  }) : waveformIdsByKey = Map.unmodifiable(waveformIdsByKey),
       slotPlansByChannel = Map.unmodifiable(slotPlansByChannel),
       repairedChannels = Set.unmodifiable(repairedChannels),
       usedAuthorityDefaultChannels = Set.unmodifiable(
         usedAuthorityDefaultChannels,
       );

  final CatalogRepairPlan? catalogPlan;
  final CustomWaveformIntegrityPlan? customIntegrityPlan;
  final Map<String, int> waveformIdsByKey;
  final Map<WaveformChannel, FavoriteSlotPlan> slotPlansByChannel;
  final Set<WaveformChannel> repairedChannels;
  final Set<WaveformChannel> usedAuthorityDefaultChannels;
  final bool catalogStateWritten;
}

/// Runs the existing pure planners and table components in one DB transaction.
///
/// This is intentionally not registered in Providers yet. Callers own when a
/// repair is triggered; this class owns only the transaction-local sequence.
class ControllerConfigurationRepairCoordinator {
  ControllerConfigurationRepairCoordinator(
    this._dao, {
    OfficialIdentityClassifier identityClassifier =
        const OfficialIdentityClassifier(),
    OfficialCatalogDiffPlanner catalogDiffPlanner =
        const OfficialCatalogDiffPlanner(),
    CustomWaveformIntegrityPlanner customIntegrityPlanner =
        const CustomWaveformIntegrityPlanner(),
    FavoriteSlotValidator favoriteSlotValidator = const FavoriteSlotValidator(),
    FavoriteSlotNormalizer favoriteSlotNormalizer =
        const FavoriteSlotNormalizer(),
    PersistedWaveformRowAuditor persistedWaveformRowAuditor =
        const PersistedWaveformRowAuditor(),
    PersistedFavoriteSlotRowAuditor persistedFavoriteSlotRowAuditor =
        const PersistedFavoriteSlotRowAuditor(),
  }) : _identityClassifier = identityClassifier,
       _catalogDiffPlanner = catalogDiffPlanner,
       _customIntegrityPlanner = customIntegrityPlanner,
       _favoriteSlotValidator = favoriteSlotValidator,
       _favoriteSlotNormalizer = favoriteSlotNormalizer,
       _persistedWaveformRowAuditor = persistedWaveformRowAuditor,
       _persistedFavoriteSlotRowAuditor = persistedFavoriteSlotRowAuditor,
       _waveformTable = WaveformTableComponent(_dao),
       _slotPlanApplier = FavoriteSlotPlanApplier(_dao);

  final ControllerDao _dao;
  final OfficialIdentityClassifier _identityClassifier;
  final OfficialCatalogDiffPlanner _catalogDiffPlanner;
  final CustomWaveformIntegrityPlanner _customIntegrityPlanner;
  final FavoriteSlotValidator _favoriteSlotValidator;
  final FavoriteSlotNormalizer _favoriteSlotNormalizer;
  final PersistedWaveformRowAuditor _persistedWaveformRowAuditor;
  final PersistedFavoriteSlotRowAuditor _persistedFavoriteSlotRowAuditor;
  final WaveformTableComponent _waveformTable;
  final FavoriteSlotPlanApplier _slotPlanApplier;

  Future<ControllerConfigurationRepairSummary> repairInTransaction(
    ControllerConfigurationRepairRequest request,
  ) => _dao.runInTransaction(() => _repair(request));

  Future<ControllerConfigurationRepairSummary> _repair(
    ControllerConfigurationRepairRequest request,
  ) async {
    if (request.resetMode ==
        ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults) {
      return _rebuildAllToAuthorityDefaults(request);
    }
    final persistedWaveformRows = await _dao.getAllWaveforms();
    final persistedSlotRows = await _dao.getAllFavoriteSlots();
    final waveformAudit = _persistedWaveformRowAuditor.audit(
      _toPersistedWaveformRows(persistedWaveformRows),
    );
    final slotAudit = _persistedFavoriteSlotRowAuditor.audit(
      _toPersistedFavoriteSlotRows(persistedSlotRows),
    );
    final auditedDeletedWaveformIds =
        waveformAudit.rejectedPersistedWaveformIds;
    final auditedDeletedSlotIds = slotAudit.rejectedPersistedSlotIds;
    final auditAffectedChannels = _auditAffectedChannels(
      persistedSlotRows: persistedSlotRows,
      deletedWaveformIds: auditedDeletedWaveformIds,
      rejectedSlotRows: slotAudit.rejectedRows,
    );

    // Decode failures must be removed before any enum conversion or catalog
    // planning. A bad waveform can occupy a globally unique key; remove its
    // slots first, then delete its waveform/keyframe rows.
    await _dao.deleteFavoriteSlotsByIdsInTransaction(auditedDeletedSlotIds);
    for (final waveformId in auditedDeletedWaveformIds) {
      await _dao.deleteFavoriteSlotsForWaveform(waveformId);
    }
    if (auditedDeletedWaveformIds.isNotEmpty) {
      await _waveformTable.applyInTransaction(
        WaveformTablePlan(deleteWaveformIds: auditedDeletedWaveformIds),
      );
    }

    final initialWaveforms = waveformAudit.decodedWaveforms;
    final initialSlots = slotAudit.decodedSlots
        .where((slot) => !auditedDeletedWaveformIds.contains(slot.waveformId))
        .toList(growable: false);
    final localRows = _classifyLocalRows(request, initialWaveforms);
    final catalogPlan = _buildCatalogPlan(request, localRows, initialSlots);

    // An incorrectly-channelled row can keep the Authority waveform_key
    // occupied. Its slots must be removed before deleting it, otherwise the
    // subsequent insert would violate either FK RESTRICT or waveform_key UNIQUE.
    final preInsertDeletes = _preInsertConflictingDeletes(
      catalogPlan,
      initialWaveforms,
    );
    for (final id in preInsertDeletes) {
      await _dao.deleteFavoriteSlotsForWaveform(id);
    }
    if (preInsertDeletes.isNotEmpty) {
      await _waveformTable.applyInTransaction(
        WaveformTablePlan(deleteWaveformIds: preInsertDeletes),
      );
    }

    final upserts = <WaveformTableUpsert>[
      if (catalogPlan != null)
        ...catalogPlan.insertOfficial.map(
          (waveform) => WaveformTableUpsert(waveform.copyWith(id: 0)),
        ),
      if (catalogPlan != null)
        ...catalogPlan.updateInPlace.map(
          (update) => WaveformTableUpsert(
            update.authorityWaveform.copyWith(id: update.waveformId),
          ),
        ),
    ];
    final writeResult = await _waveformTable.applyInTransaction(
      WaveformTablePlan(upserts: upserts),
    );

    final waveformsAfterOfficial = _finalWaveforms(
      initialWaveforms: initialWaveforms,
      catalogPlan: catalogPlan,
      preInsertDeletes: preInsertDeletes,
      upsertIdsByKey: writeResult.idsByWaveformKey,
    );
    final customIntegrityPlan = _buildCustomIntegrityPlan(
      request: request,
      localRows: localRows,
      officialWaveforms: waveformsAfterOfficial.where(
        (waveform) => waveform.effectiveKind == WaveformKind.official,
      ),
      slots: initialSlots,
    );
    final finalWaveforms = [
      for (final waveform in waveformsAfterOfficial)
        if (!(customIntegrityPlan?.deleteWaveformIds.contains(waveform.id) ??
            false))
          waveform,
    ];
    final finalIdsByKey = {
      for (final waveform in finalWaveforms) waveform.waveformKey: waveform.id,
    };
    final affectedChannels = _affectedChannels(
      request: request,
      catalogPlan: catalogPlan,
      customIntegrityPlan: customIntegrityPlan,
      initialSlots: initialSlots,
      auditAffectedChannels: auditAffectedChannels,
    );
    final slotPlans = _buildSlotPlans(
      request: request,
      channels: affectedChannels,
      finalWaveforms: finalWaveforms,
      finalIdsByKey: finalIdsByKey,
      initialSlots: initialSlots,
      invalidatedWaveformIds: {
        ...?catalogPlan?.deleteFavoriteSlotById,
        ...?customIntegrityPlan?.invalidateFavoriteSlotByWaveformId,
        ...preInsertDeletes,
      },
      remapCandidates: [
        ...?catalogPlan?.remapFavoriteSlotByKeyNChannel,
        ...?customIntegrityPlan?.remapFavoriteSlotCandidates,
      ],
    );
    final slotPlansToApply = {
      for (final entry in slotPlans.entries)
        if (_hasLogicalSlotChange(initialSlots, entry.value))
          entry.key: entry.value,
    };
    await _slotPlanApplier.applyAllInTransaction(slotPlansToApply.values);

    final remainingDeletes = {
      ...?catalogPlan?.deleteWaveformIds,
      ...?customIntegrityPlan?.deleteWaveformIds,
    }.difference(preInsertDeletes);
    if (remainingDeletes.isNotEmpty) {
      await _waveformTable.applyInTransaction(
        WaveformTablePlan(deleteWaveformIds: remainingDeletes),
      );
    }
    final catalogStateWritten = await _shouldWriteCatalogState(
      request.catalogState,
      catalogPlan,
    );
    if (catalogStateWritten) {
      final state = request.catalogState!;
      _validateCatalogState(state);
      await _dao.upsertOfficialCatalogState(
        OfficialCatalogStateCompanion.insert(
          source: Value(state.source),
          catalogRevision: Value(state.catalogRevision),
          catalogHash: Value(state.catalogHash),
          lastSuccessfulRefreshAt: Value(DateTime.now()),
        ),
      );
    }
    return ControllerConfigurationRepairSummary(
      catalogPlan: catalogPlan,
      customIntegrityPlan: customIntegrityPlan,
      waveformIdsByKey: finalIdsByKey,
      slotPlansByChannel: slotPlans,
      repairedChannels: slotPlans.keys.toSet(),
      usedAuthorityDefaultChannels: {
        for (final entry in slotPlans.entries)
          if (entry.value.usedAuthorityDefaults) entry.key,
      },
      catalogStateWritten: catalogStateWritten,
    );
  }

  Future<ControllerConfigurationRepairSummary> _rebuildAllToAuthorityDefaults(
    ControllerConfigurationRepairRequest request,
  ) async {
    final authority = request.authority!.snapshot;

    // This is deliberately a wholesale replacement, rather than catalog
    // reconciliation. It can recover rows that cannot be decoded into the
    // domain model, and it must not preserve a custom row or an old ID.
    await _dao.clearWaveformConfigurationInTransaction();

    final waveformWrite = await _waveformTable.applyInTransaction(
      WaveformTablePlan(
        upserts: [
          for (final waveform in authority.waveforms)
            WaveformTableUpsert(waveform.copyWith(id: 0)),
        ],
      ),
    );
    final finalWaveforms = [
      for (final waveform in authority.waveforms)
        waveform.copyWith(
          id: waveformWrite.idsByWaveformKey[waveform.waveformKey]!,
        ),
    ];
    final finalIdsByKey = {
      for (final waveform in finalWaveforms) waveform.waveformKey: waveform.id,
    };
    final slotPlans = _buildSlotPlans(
      request: request,
      channels: request.targetChannels,
      finalWaveforms: finalWaveforms,
      finalIdsByKey: finalIdsByKey,
      initialSlots: const [],
      invalidatedWaveformIds: const {},
      remapCandidates: const [],
    );
    await _slotPlanApplier.applyAllInTransaction(slotPlans.values);

    final state = request.catalogState!;
    _validateCatalogState(state);
    await _dao.upsertOfficialCatalogState(
      OfficialCatalogStateCompanion.insert(
        source: Value(state.source),
        catalogRevision: Value(state.catalogRevision),
        catalogHash: Value(state.catalogHash),
        lastSuccessfulRefreshAt: Value(DateTime.now()),
      ),
    );
    return ControllerConfigurationRepairSummary(
      catalogPlan: null,
      customIntegrityPlan: null,
      waveformIdsByKey: finalIdsByKey,
      slotPlansByChannel: slotPlans,
      repairedChannels: slotPlans.keys.toSet(),
      usedAuthorityDefaultChannels: slotPlans.keys.toSet(),
      catalogStateWritten: true,
    );
  }

  List<OfficialCatalogLocalRow> _classifyLocalRows(
    ControllerConfigurationRepairRequest request,
    List<Waveform> waveforms,
  ) {
    final authorityByKey =
        request.authority?.snapshot.authorityByKey ??
        const <String, Waveform>{};
    return [
      for (final waveform in waveforms)
        OfficialCatalogLocalRow(
          waveform: waveform,
          identity: _identityClassifier.classify(
            waveform: waveform,
            authorityByKey: authorityByKey,
            legacyOfficialKeyAliases: request.legacyOfficialKeyAliases,
          ),
        ),
    ];
  }

  CatalogRepairPlan? _buildCatalogPlan(
    ControllerConfigurationRepairRequest request,
    List<OfficialCatalogLocalRow> localRows,
    List<FavoriteSlot> slots,
  ) {
    if (!request.catalogReconciliation) return null;
    final authority = request.authority!.snapshot;
    return _catalogDiffPlanner.plan(
      authority: authority.waveforms,
      localRows: localRows,
      favoriteSlots: slots,
    );
  }

  CustomWaveformIntegrityPlan? _buildCustomIntegrityPlan({
    required ControllerConfigurationRepairRequest request,
    required List<OfficialCatalogLocalRow> localRows,
    required Iterable<Waveform> officialWaveforms,
    required Iterable<FavoriteSlot> slots,
  }) {
    if (!request.customIntegrityAudit) return null;
    return _customIntegrityPlanner.plan(
      CustomWaveformIntegrityPlanningRequest(
        localCustomWaveforms: localRows
            .where((row) => row.identity.kind == OfficialIdentityKind.custom)
            .map((row) => row.waveform),
        finalOfficialWaveforms: officialWaveforms,
        favoriteSlots: slots,
      ),
    );
  }

  bool _hasOfficialCatalogMutation(CatalogRepairPlan? plan) =>
      plan != null &&
      (plan.insertOfficial.isNotEmpty ||
          plan.updateInPlace.isNotEmpty ||
          plan.deleteWaveformIds.isNotEmpty);

  Future<bool> _shouldWriteCatalogState(
    OfficialCatalogStateWrite? requested,
    CatalogRepairPlan? catalogPlan,
  ) async {
    if (requested == null) return false;
    if (_hasOfficialCatalogMutation(catalogPlan)) return true;
    final existing = await _dao.getOfficialCatalogState();
    return existing == null ||
        existing.source != requested.source ||
        existing.catalogRevision != requested.catalogRevision ||
        existing.catalogHash != requested.catalogHash;
  }

  bool _hasLogicalSlotChange(
    List<FavoriteSlot> initialSlots,
    FavoriteSlotPlan targetPlan,
  ) {
    final original =
        initialSlots
            .where((slot) => slot.channel == targetPlan.channel)
            .toList()
          ..sort(_compareLogicalSlots);
    final target = targetPlan.slots.toList()..sort(_compareLogicalSlots);
    if (original.length != target.length) return true;
    for (var index = 0; index < original.length; index++) {
      final before = original[index];
      final after = target[index];
      if (before.page != after.page ||
          before.index != after.index ||
          before.waveformId != after.waveformId) {
        return true;
      }
    }
    return false;
  }

  int _compareLogicalSlots(FavoriteSlot left, FavoriteSlot right) {
    final page = left.page.compareTo(right.page);
    if (page != 0) return page;
    final index = left.index.compareTo(right.index);
    if (index != 0) return index;
    return left.waveformId.compareTo(right.waveformId);
  }

  Set<int> _preInsertConflictingDeletes(
    CatalogRepairPlan? plan,
    List<Waveform> initialWaveforms,
  ) {
    if (plan == null || plan.insertOfficial.isEmpty) return const {};
    final insertKeys =
        plan.insertOfficial.map((item) => item.waveformKey).toSet();
    return {
      for (final waveform in initialWaveforms)
        if (plan.deleteWaveformIds.contains(waveform.id) &&
            insertKeys.contains(waveform.waveformKey))
          waveform.id,
    };
  }

  List<Waveform> _finalWaveforms({
    required List<Waveform> initialWaveforms,
    required CatalogRepairPlan? catalogPlan,
    required Set<int> preInsertDeletes,
    required Map<String, int> upsertIdsByKey,
  }) {
    final deleted = catalogPlan?.deleteWaveformIds ?? const <int>{};
    final updateById = {
      for (final update
          in catalogPlan?.updateInPlace ?? const <OfficialCatalogUpdate>[])
        update.waveformId: update.authorityWaveform.copyWith(
          id: update.waveformId,
        ),
    };
    final finalRows = <Waveform>[
      for (final waveform in initialWaveforms)
        if (!deleted.contains(waveform.id) &&
            !preInsertDeletes.contains(waveform.id))
          updateById[waveform.id] ?? waveform,
      for (final inserted in catalogPlan?.insertOfficial ?? const <Waveform>[])
        inserted.copyWith(id: upsertIdsByKey[inserted.waveformKey]!),
    ];
    return List.unmodifiable(finalRows);
  }

  Set<WaveformChannel> _affectedChannels({
    required ControllerConfigurationRepairRequest request,
    required CatalogRepairPlan? catalogPlan,
    required CustomWaveformIntegrityPlan? customIntegrityPlan,
    required List<FavoriteSlot> initialSlots,
    required Set<WaveformChannel> auditAffectedChannels,
  }) => {
    ...request.targetChannels,
    ...auditAffectedChannels,
    if (catalogPlan != null)
      for (final candidate in catalogPlan.remapFavoriteSlotByKeyNChannel)
        candidate.channel,
    if (catalogPlan != null)
      for (final slot in initialSlots)
        if (catalogPlan.deleteFavoriteSlotById.contains(slot.waveformId))
          slot.channel,
    if (customIntegrityPlan != null)
      for (final candidate in customIntegrityPlan.remapFavoriteSlotCandidates)
        candidate.channel,
    if (customIntegrityPlan != null)
      for (final slot in initialSlots)
        if (customIntegrityPlan.invalidateFavoriteSlotByWaveformId.contains(
          slot.waveformId,
        ))
          slot.channel,
  };

  Map<WaveformChannel, FavoriteSlotPlan> _buildSlotPlans({
    required ControllerConfigurationRepairRequest request,
    required Set<WaveformChannel> channels,
    required List<Waveform> finalWaveforms,
    required Map<String, int> finalIdsByKey,
    required List<FavoriteSlot> initialSlots,
    required Set<int> invalidatedWaveformIds,
    required Iterable<FavoriteSlotRemapCandidate> remapCandidates,
  }) {
    final eligible = [
      for (final waveform in finalWaveforms)
        FavoriteSlotEligibleWaveform(
          id: waveform.id,
          waveformKey: waveform.waveformKey,
          channel: waveform.channel,
        ),
    ];
    final plans = {
      for (final channel in channels)
        channel: _planChannelSlots(
          request: request,
          channel: channel,
          eligible: eligible,
          candidateSlots: initialSlots,
          invalidatedWaveformIds: invalidatedWaveformIds,
          remapCandidates: remapCandidates,
          finalWaveforms: finalWaveforms,
          finalIdsByKey: finalIdsByKey,
        ),
    };
    for (final plan in plans.values) {
      final validation = _favoriteSlotValidator.validatePlan(
        FavoriteSlotPlanValidationRequest(
          plan: plan,
          eligibleWaveforms: eligible,
          pageCount: _favoriteSlotNormalizer.pageCount,
          slotsPerPage: _favoriteSlotNormalizer.slotsPerPage,
        ),
      );
      if (!validation.isValid) {
        throw StateError('Calculated favorite slot plan is invalid');
      }
    }
    return plans;
  }

  FavoriteSlotPlan _planChannelSlots({
    required ControllerConfigurationRepairRequest request,
    required WaveformChannel channel,
    required List<FavoriteSlotEligibleWaveform> eligible,
    required List<FavoriteSlot> candidateSlots,
    required Set<int> invalidatedWaveformIds,
    required Iterable<FavoriteSlotRemapCandidate> remapCandidates,
    required List<Waveform> finalWaveforms,
    required Map<String, int> finalIdsByKey,
  }) {
    if (request.slotPolicy ==
        ControllerConfigurationSlotPolicy.explicitResetToAuthorityDefaults) {
      final defaults = request.authority!.snapshot.waveforms
          .where((waveform) => waveform.channel == channel)
          .map(
            (waveform) => FavoriteSlot(
              channel: channel,
              page: _slotPageForIndex(
                request.authority!.snapshot.waveforms
                    .where((item) => item.channel == channel)
                    .toList()
                    .indexOf(waveform),
              ),
              index: _slotIndexForIndex(
                request.authority!.snapshot.waveforms
                    .where((item) => item.channel == channel)
                    .toList()
                    .indexOf(waveform),
              ),
              waveformId: finalIdsByKey[waveform.waveformKey]!,
            ),
          );
      return _favoriteSlotNormalizer.plan(
        FavoriteSlotReconciliationRequest(
          channel: channel,
          eligibleWaveforms: eligible,
          candidateSlots: defaults,
          invalidatedWaveformIds: invalidatedWaveformIds,
          remapCandidates: remapCandidates,
          emptyResolution: const FavoriteSlotFailWhenEmpty(),
        ),
      );
    }
    final emptyResolution = switch (request.slotPolicy) {
      ControllerConfigurationSlotPolicy.ensureAuthorityDefaultsWhenEmpty =>
        _authorityDefaultsFor(channel, request, finalWaveforms, finalIdsByKey),
      _ => const FavoriteSlotFailWhenEmpty(),
    };
    final plan = _favoriteSlotNormalizer.plan(
      FavoriteSlotReconciliationRequest(
        channel: channel,
        eligibleWaveforms: eligible,
        candidateSlots: candidateSlots,
        invalidatedWaveformIds: invalidatedWaveformIds,
        remapCandidates: remapCandidates,
        emptyResolution: emptyResolution,
      ),
    );
    if (plan.outcome == FavoriteSlotPlanOutcome.applied) return plan;
    if (request.slotPolicy ==
        ControllerConfigurationSlotPolicy.preserveIfPossible) {
      return FavoriteSlotPlan(
        channel: channel,
        slots: const [],
        outcome: FavoriteSlotPlanOutcome.applied,
        discardedCandidates: plan.discardedCandidates,
      );
    }
    throw StateError('No usable favorite slot for ${channel.name}');
  }

  FavoriteSlotEmptyResolution _authorityDefaultsFor(
    WaveformChannel channel,
    ControllerConfigurationRepairRequest request,
    List<Waveform> finalWaveforms,
    Map<String, int> finalIdsByKey,
  ) {
    final keys = request.authorityDefaultWaveformKeysByChannel[channel];
    if (keys == null || keys.isEmpty) {
      return const FavoriteSlotFailWhenEmpty();
    }
    final ids = <int>[];
    for (final key in keys.take(
      _favoriteSlotNormalizer.pageCount * _favoriteSlotNormalizer.slotsPerPage,
    )) {
      final waveform =
          finalWaveforms.where((item) => item.waveformKey == key).firstOrNull;
      final id = finalIdsByKey[key];
      if (waveform == null || waveform.channel != channel || id == null) {
        return const FavoriteSlotFailWhenEmpty();
      }
      ids.add(id);
    }
    if (ids.isEmpty) {
      return const FavoriteSlotFailWhenEmpty();
    }
    return FavoriteSlotRestoreAuthorityDefaults(ids);
  }

  int _slotPageForIndex(int index) =>
      index ~/ _favoriteSlotNormalizer.slotsPerPage;
  int _slotIndexForIndex(int index) =>
      index % _favoriteSlotNormalizer.slotsPerPage;

  Iterable<PersistedWaveformRow> _toPersistedWaveformRows(
    Iterable<WaveformWithKeyframes> rows,
  ) sync* {
    for (final row in rows) {
      yield PersistedWaveformRow(
        id: row.waveform.id,
        waveformKey: row.waveform.waveformKey,
        name: row.waveform.name,
        channel: row.waveform.channel,
        durationMs: row.waveform.durationMs,
        signalIntervalMs: row.waveform.signalIntervalMs,
        signalDelayMs: row.waveform.signalDelayMs,
        kind: row.waveform.kind,
        officialKey: row.waveform.officialKey,
        contentRevision: row.waveform.contentRevision,
        isBuiltIn: row.waveform.isBuiltIn,
        createdAt: row.waveform.createdAt,
        updatedAt: row.waveform.updatedAt,
        keyframes: [
          for (final keyframe in row.keyframes)
            WaveformKeyframe(timeMs: keyframe.timeMs, value: keyframe.value),
        ],
      );
    }
  }

  Iterable<PersistedFavoriteSlotRow> _toPersistedFavoriteSlotRows(
    Iterable<db.FavoriteSlot> rows,
  ) sync* {
    for (final row in rows) {
      yield PersistedFavoriteSlotRow(
        id: row.id,
        channel: row.channel,
        page: row.page,
        index: row.slotIndex,
        waveformId: row.waveformId,
      );
    }
  }

  Set<WaveformChannel> _auditAffectedChannels({
    required Iterable<db.FavoriteSlot> persistedSlotRows,
    required Set<int> deletedWaveformIds,
    required Iterable<PersistedFavoriteSlotRowRejection> rejectedSlotRows,
  }) => {
    for (final row in persistedSlotRows)
      if (deletedWaveformIds.contains(row.waveformId))
        if (_tryParseChannel(row.channel) case final channel?) channel,
    for (final rejection in rejectedSlotRows)
      if (_tryParseChannel(rejection.row.channel) case final channel?) channel,
  };

  WaveformChannel? _tryParseChannel(String value) => switch (value) {
    'swing' => WaveformChannel.swing,
    'vibration' => WaveformChannel.vibration,
    _ => null,
  };

  void _validateCatalogState(OfficialCatalogStateWrite state) {
    if (state.source.trim().isEmpty ||
        state.catalogRevision <= 0 ||
        state.catalogHash.trim().isEmpty) {
      throw ArgumentError('Invalid official catalog state metadata');
    }
  }
}
