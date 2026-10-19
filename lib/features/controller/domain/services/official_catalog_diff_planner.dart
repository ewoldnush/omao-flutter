import '../models/favorite_slot.dart';
import '../models/waveform.dart';
import 'favorite_slot_remap_candidate.dart';
import 'official_identity_classifier.dart';
import 'waveform_duplicate_resolution_planner.dart';
import 'waveform_duplicate_survivor_selector.dart';

export 'favorite_slot_remap_candidate.dart';

/// A local waveform together with the identity decided by
/// [OfficialIdentityClassifier].
///
/// The planner deliberately consumes this result instead of inferring an
/// official identity again. That keeps legacy-key compatibility in one place.
class OfficialCatalogLocalRow {
  OfficialCatalogLocalRow({required this.waveform, required this.identity})
    : assert(waveform.id == identity.waveformId);

  final Waveform waveform;
  final OfficialIdentityClassification identity;
}

/// An in-place replacement of the content of one existing official row.
class OfficialCatalogUpdate {
  const OfficialCatalogUpdate({
    required this.waveformId,
    required this.authorityWaveform,
  });

  final int waveformId;
  final Waveform authorityWaveform;
}

enum OfficialCatalogDiagnosticKind {
  retained,
  insertedMissing,
  updatedInPlace,
  deletedDuplicate,
  deletedWrongChannel,
  deletedUnrecognized,
}

class OfficialCatalogDiagnostic {
  const OfficialCatalogDiagnostic({
    required this.kind,
    this.waveformId,
    this.officialKey,
  });

  final OfficialCatalogDiagnosticKind kind;
  final int? waveformId;
  final String? officialKey;
}

/// Pure result later executed by the catalog repair coordinator.
///
/// Slot deletion is expressed by source waveform id. When an id is also in
/// [remapFavoriteSlotByKeyNChannel], the coordinator first remaps only slots
/// in that candidate's [FavoriteSlotRemapCandidate.channel], then removes any
/// remaining references to the deleted id. This keeps malformed cross-channel
/// slot references from being migrated across channels.
class CatalogRepairPlan {
  CatalogRepairPlan({
    Iterable<int> retainedOfficialIds = const [],
    Iterable<Waveform> insertOfficial = const [],
    Iterable<OfficialCatalogUpdate> updateInPlace = const [],
    Iterable<int> deleteWaveformIds = const [],
    Iterable<int> deleteFavoriteSlotById = const [],
    Iterable<FavoriteSlotRemapCandidate> remapFavoriteSlotByKeyNChannel =
        const [],
    Iterable<OfficialCatalogDiagnostic> diagnostics = const [],
  }) : retainedOfficialIds = Set.unmodifiable(retainedOfficialIds),
       insertOfficial = List.unmodifiable(insertOfficial),
       updateInPlace = List.unmodifiable(updateInPlace),
       deleteWaveformIds = Set.unmodifiable(deleteWaveformIds),
       deleteFavoriteSlotById = Set.unmodifiable(deleteFavoriteSlotById),
       remapFavoriteSlotByKeyNChannel = List.unmodifiable(
         remapFavoriteSlotByKeyNChannel,
       ),
       diagnostics = List.unmodifiable(diagnostics);

  final Set<int> retainedOfficialIds;
  final List<Waveform> insertOfficial;
  final List<OfficialCatalogUpdate> updateInPlace;
  final Set<int> deleteWaveformIds;

  /// Deleted waveform ids whose remaining slot references must be removed.
  final Set<int> deleteFavoriteSlotById;
  final List<FavoriteSlotRemapCandidate> remapFavoriteSlotByKeyNChannel;
  final List<OfficialCatalogDiagnostic> diagnostics;
}

/// Produces an official-catalog repair plan without reading or writing storage.
class OfficialCatalogDiffPlanner {
  const OfficialCatalogDiffPlanner({
    WaveformDuplicateSurvivorSelector survivorSelector =
        const WaveformDuplicateSurvivorSelector(),
    WaveformDuplicateResolutionPlanner duplicateResolutionPlanner =
        const WaveformDuplicateResolutionPlanner(),
  }) : _survivorSelector = survivorSelector,
       _duplicateResolutionPlanner = duplicateResolutionPlanner;

  final WaveformDuplicateSurvivorSelector _survivorSelector;
  final WaveformDuplicateResolutionPlanner _duplicateResolutionPlanner;

  CatalogRepairPlan plan({
    required Iterable<Waveform> authority,
    required Iterable<OfficialCatalogLocalRow> localRows,
    required Iterable<FavoriteSlot> favoriteSlots,
  }) {
    final authorityByKey = _indexAuthority(authority);
    final rows = List<OfficialCatalogLocalRow>.unmodifiable(localRows);
    final slots = List<FavoriteSlot>.unmodifiable(favoriteSlots);
    final slotsByWaveformId = <int, List<FavoriteSlot>>{};
    for (final slot in slots) {
      slotsByWaveformId.putIfAbsent(slot.waveformId, () => []).add(slot);
    }

    final candidatesByKey = <String, List<OfficialCatalogLocalRow>>{};
    final unrecognized = <OfficialCatalogLocalRow>[];
    for (final row in rows) {
      final classification = row.identity;
      if (classification.kind == OfficialIdentityKind.custom) continue;
      final key = classification.authorityOfficialKey;
      if (classification.kind == OfficialIdentityKind.official &&
          key != null &&
          authorityByKey.containsKey(key)) {
        candidatesByKey.putIfAbsent(key, () => []).add(row);
      } else {
        unrecognized.add(row);
      }
    }

    final retained = <int>{};
    final inserts = <Waveform>[];
    final updates = <OfficialCatalogUpdate>[];
    final deletes = <int>{};
    final deleteSlots = <int>{};
    final remaps = <FavoriteSlotRemapCandidate>[];
    final diagnostics = <OfficialCatalogDiagnostic>[];

    void deleteRow(
      OfficialCatalogLocalRow row, {
      required OfficialCatalogDiagnosticKind reason,
      Waveform? remapTarget,
    }) {
      deletes.add(row.waveform.id);
      diagnostics.add(
        OfficialCatalogDiagnostic(
          kind: reason,
          waveformId: row.waveform.id,
          officialKey: row.identity.authorityOfficialKey,
        ),
      );
      if (!slotsByWaveformId.containsKey(row.waveform.id)) return;

      // A row whose persisted channel conflicts with Authority must never
      // redirect a slot into another channel.
      if (remapTarget != null && row.waveform.channel == remapTarget.channel) {
        remaps.add(
          FavoriteSlotRemapCandidate(
            sourceWaveformId: row.waveform.id,
            targetWaveformKey: remapTarget.waveformKey,
            channel: remapTarget.channel,
          ),
        );
      }
      // The coordinator removes references not covered by a same-channel
      // remap (and all references when no remap exists).
      deleteSlots.add(row.waveform.id);
    }

    for (final entry in authorityByKey.entries) {
      final authorityWaveform = entry.value;
      final candidates = candidatesByKey.remove(entry.key) ?? const [];
      final sameChannel = candidates
          .where((row) => row.waveform.channel == authorityWaveform.channel)
          .toList(growable: false);
      final survivorSelection =
          sameChannel.isEmpty
              ? null
              : _survivorSelector.select(
                WaveformDuplicateSurvivorSelectionRequest(
                  conflictKind: WaveformDuplicateConflictKind.officialKey,
                  channel: authorityWaveform.channel,
                  candidates: sameChannel.map(
                    (row) => WaveformDuplicateCandidate(
                      waveform: row.waveform,
                      priority:
                          _contentEquals(row.waveform, authorityWaveform)
                              ? WaveformDuplicateCandidatePriority.preferred
                              : WaveformDuplicateCandidatePriority.normal,
                    ),
                  ),
                ),
              );
      final survivor =
          survivorSelection == null
              ? null
              : sameChannel.singleWhere(
                (row) => row.waveform.id == survivorSelection.survivorId,
              );

      if (survivor == null) {
        inserts.add(authorityWaveform);
        diagnostics.add(
          OfficialCatalogDiagnostic(
            kind: OfficialCatalogDiagnosticKind.insertedMissing,
            officialKey: entry.key,
          ),
        );
        _planDuplicateCleanup(
          survivorSelection: WaveformDuplicateSurvivorSelection(
            survivorId: null,
            survivorWaveformKey: authorityWaveform.waveformKey.trim(),
            discardedIds: candidates.map((candidate) => candidate.waveform.id),
            reason: WaveformDuplicateSurvivorReason.authorityConfirmedOfficial,
          ),
          target: authorityWaveform.copyWith(id: -1),
          discardedRows: candidates,
          slots: slots,
          deleteWaveformIds: deletes,
          deleteFavoriteSlotById: deleteSlots,
          remapCandidates: remaps,
        );
        for (final candidate in candidates) {
          diagnostics.add(
            OfficialCatalogDiagnostic(
              kind: OfficialCatalogDiagnosticKind.deletedWrongChannel,
              waveformId: candidate.waveform.id,
              officialKey: candidate.identity.authorityOfficialKey,
            ),
          );
        }
        continue;
      }

      final isContentEqual = _contentEquals(
        survivor.waveform,
        authorityWaveform,
      );
      if (isContentEqual) {
        retained.add(survivor.waveform.id);
        diagnostics.add(
          OfficialCatalogDiagnostic(
            kind: OfficialCatalogDiagnosticKind.retained,
            waveformId: survivor.waveform.id,
            officialKey: entry.key,
          ),
        );
      } else {
        updates.add(
          OfficialCatalogUpdate(
            waveformId: survivor.waveform.id,
            authorityWaveform: authorityWaveform,
          ),
        );
        diagnostics.add(
          OfficialCatalogDiagnostic(
            kind: OfficialCatalogDiagnosticKind.updatedInPlace,
            waveformId: survivor.waveform.id,
            officialKey: entry.key,
          ),
        );
      }
      final discardedRows = candidates
          .where((candidate) => candidate.waveform.id != survivor.waveform.id)
          .toList(growable: false);
      _planDuplicateCleanup(
        survivorSelection: WaveformDuplicateSurvivorSelection(
          survivorId: survivor.waveform.id,
          survivorWaveformKey: authorityWaveform.waveformKey.trim(),
          discardedIds: discardedRows.map((candidate) => candidate.waveform.id),
          reason: survivorSelection!.reason,
        ),
        target: authorityWaveform.copyWith(id: survivor.waveform.id),
        discardedRows: discardedRows,
        slots: slots,
        deleteWaveformIds: deletes,
        deleteFavoriteSlotById: deleteSlots,
        remapCandidates: remaps,
      );
      for (final candidate in discardedRows) {
        diagnostics.add(
          OfficialCatalogDiagnostic(
            kind:
                candidate.waveform.channel == authorityWaveform.channel
                    ? OfficialCatalogDiagnosticKind.deletedDuplicate
                    : OfficialCatalogDiagnosticKind.deletedWrongChannel,
            waveformId: candidate.waveform.id,
            officialKey: candidate.identity.authorityOfficialKey,
          ),
        );
      }
    }

    // This also protects us if a caller supplied a classification that was
    // official but points outside the validated Authority.
    for (final rowsForUnknownKey in candidatesByKey.values) {
      for (final row in rowsForUnknownKey) {
        deleteRow(
          row,
          reason: OfficialCatalogDiagnosticKind.deletedUnrecognized,
        );
      }
    }
    for (final row in unrecognized) {
      deleteRow(row, reason: OfficialCatalogDiagnosticKind.deletedUnrecognized);
    }

    return CatalogRepairPlan(
      retainedOfficialIds: retained,
      insertOfficial: inserts,
      updateInPlace: updates,
      deleteWaveformIds: deletes,
      deleteFavoriteSlotById: deleteSlots,
      remapFavoriteSlotByKeyNChannel: remaps,
      diagnostics: diagnostics,
    );
  }

  Map<String, Waveform> _indexAuthority(Iterable<Waveform> authority) {
    final indexed = <String, Waveform>{};
    for (final waveform in authority) {
      final key = waveform.officialKey?.trim();
      if (key == null || key.isEmpty || waveform.waveformKey.trim().isEmpty) {
        throw ArgumentError.value(
          waveform,
          'authority',
          'Invalid Authority row',
        );
      }
      if (indexed.containsKey(key)) {
        throw ArgumentError.value(key, 'authority', 'Duplicate officialKey');
      }
      indexed[key] = waveform;
    }
    return Map.unmodifiable(indexed);
  }

  void _planDuplicateCleanup({
    required WaveformDuplicateSurvivorSelection survivorSelection,
    required Waveform target,
    required Iterable<OfficialCatalogLocalRow> discardedRows,
    required Iterable<FavoriteSlot> slots,
    required Set<int> deleteWaveformIds,
    required Set<int> deleteFavoriteSlotById,
    required List<FavoriteSlotRemapCandidate> remapCandidates,
  }) {
    final discarded = List<OfficialCatalogLocalRow>.of(discardedRows);
    if (discarded.isEmpty) return;
    final resolution = _duplicateResolutionPlanner.plan(
      WaveformDuplicateResolutionRequest(
        selection: survivorSelection,
        survivor: target,
        discarded: discarded.map((row) => row.waveform),
        favoriteSlots: slots,
      ),
    );
    deleteWaveformIds.addAll(resolution.deleteWaveformIds);
    deleteFavoriteSlotById.addAll(
      resolution.invalidateFavoriteSlotByWaveformId,
    );
    remapCandidates.addAll(resolution.remapCandidates);
  }

  bool _contentEquals(Waveform local, Waveform authority) =>
      local.waveformKey == authority.waveformKey &&
      local.name == authority.name &&
      local.channel == authority.channel &&
      local.durationMs == authority.durationMs &&
      local.signalIntervalMs == authority.signalIntervalMs &&
      local.signalDelayMs == authority.signalDelayMs &&
      local.effectiveKind == authority.effectiveKind &&
      local.officialKey?.trim() == authority.officialKey?.trim() &&
      local.contentRevision == authority.contentRevision &&
      local.isBuiltIn == authority.isBuiltIn &&
      _keyframesEqual(local.keyframes, authority.keyframes);

  bool _keyframesEqual(
    List<WaveformKeyframe> left,
    List<WaveformKeyframe> right,
  ) {
    if (left.length != right.length) return false;
    final sortedLeft = [...left]..sort(_compareKeyframes);
    final sortedRight = [...right]..sort(_compareKeyframes);
    for (var index = 0; index < sortedLeft.length; index++) {
      if (sortedLeft[index] != sortedRight[index]) return false;
    }
    return true;
  }

  int _compareKeyframes(WaveformKeyframe left, WaveformKeyframe right) {
    final time = left.timeMs.compareTo(right.timeMs);
    return time != 0 ? time : left.value.compareTo(right.value);
  }
}
