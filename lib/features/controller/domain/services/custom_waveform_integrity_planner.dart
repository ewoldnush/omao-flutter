import '../models/favorite_slot.dart';
import '../models/waveform.dart';
import 'favorite_slot_remap_candidate.dart';
import 'waveform_collection_validator.dart';
import 'waveform_content_validator.dart';
import 'waveform_duplicate_resolution_planner.dart';
import 'waveform_duplicate_survivor_selector.dart';

enum CustomWaveformIntegrityDiagnosticKind {
  deletedInvalidContent,
  deletedDuplicateWaveformKey,
  deletedDuplicateDisplayName,
  customLimitExceeded,
}

class CustomWaveformIntegrityDiagnostic {
  const CustomWaveformIntegrityDiagnostic({
    required this.kind,
    this.waveformId,
    this.channel,
  });

  final CustomWaveformIntegrityDiagnosticKind kind;
  final int? waveformId;
  final WaveformChannel? channel;
}

class CustomWaveformIntegrityPlanningRequest {
  CustomWaveformIntegrityPlanningRequest({
    required Iterable<Waveform> localCustomWaveforms,
    required Iterable<Waveform> finalOfficialWaveforms,
    required Iterable<FavoriteSlot> favoriteSlots,
    this.customLimit,
  }) : localCustomWaveforms = List.unmodifiable(localCustomWaveforms),
       finalOfficialWaveforms = List.unmodifiable(finalOfficialWaveforms),
       favoriteSlots = List.unmodifiable(favoriteSlots) {
    if (customLimit != null && customLimit! < 0) {
      throw ArgumentError.value(customLimit, 'customLimit');
    }
  }

  final List<Waveform> localCustomWaveforms;
  final List<Waveform> finalOfficialWaveforms;
  final List<FavoriteSlot> favoriteSlots;
  final int? customLimit;
}

class CustomWaveformIntegrityPlan {
  CustomWaveformIntegrityPlan({
    Iterable<int> deleteWaveformIds = const [],
    Iterable<int> invalidateFavoriteSlotByWaveformId = const [],
    Iterable<FavoriteSlotRemapCandidate> remapFavoriteSlotCandidates = const [],
    Iterable<WaveformChannel> customLimitExceededChannels = const [],
    Iterable<CustomWaveformIntegrityDiagnostic> diagnostics = const [],
  }) : deleteWaveformIds = Set.unmodifiable(deleteWaveformIds),
       invalidateFavoriteSlotByWaveformId = Set.unmodifiable(
         invalidateFavoriteSlotByWaveformId,
       ),
       remapFavoriteSlotCandidates = List.unmodifiable(
         remapFavoriteSlotCandidates,
       ),
       customLimitExceededChannels = Set.unmodifiable(
         customLimitExceededChannels,
       ),
       diagnostics = List.unmodifiable(diagnostics);

  final Set<int> deleteWaveformIds;
  final Set<int> invalidateFavoriteSlotByWaveformId;
  final List<FavoriteSlotRemapCandidate> remapFavoriteSlotCandidates;
  final Set<WaveformChannel> customLimitExceededChannels;
  final List<CustomWaveformIntegrityDiagnostic> diagnostics;
}

/// Audits persisted custom rows without reading or writing storage.
///
/// It intentionally emits only waveform changes and raw slot impacts. The
/// coordinator later combines it with official reconciliation and lets the
/// slot normalizer build the one final layout per channel.
class CustomWaveformIntegrityPlanner {
  const CustomWaveformIntegrityPlanner({
    WaveformContentValidator contentValidator =
        const WaveformContentValidator(),
    WaveformCollectionValidator collectionValidator =
        const WaveformCollectionValidator(),
    WaveformDuplicateSurvivorSelector survivorSelector =
        const WaveformDuplicateSurvivorSelector(),
    WaveformDuplicateResolutionPlanner resolutionPlanner =
        const WaveformDuplicateResolutionPlanner(),
  }) : _contentValidator = contentValidator,
       _collectionValidator = collectionValidator,
       _survivorSelector = survivorSelector,
       _resolutionPlanner = resolutionPlanner;

  final WaveformContentValidator _contentValidator;
  final WaveformCollectionValidator _collectionValidator;
  final WaveformDuplicateSurvivorSelector _survivorSelector;
  final WaveformDuplicateResolutionPlanner _resolutionPlanner;

  CustomWaveformIntegrityPlan plan(
    CustomWaveformIntegrityPlanningRequest request,
  ) {
    final deleted = <int>{};
    final invalidated = <int>{};
    final remaps = <FavoriteSlotRemapCandidate>[];
    final diagnostics = <CustomWaveformIntegrityDiagnostic>[];
    final referencedIds =
        request.favoriteSlots.map((slot) => slot.waveformId).toSet();
    final validCustoms = <int, Waveform>{};
    final validated = <int, ValidatedWaveformCandidate>{};

    for (final waveform in request.localCustomWaveforms) {
      final content = _contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: waveform,
          context: WaveformContentValidationContext.persistedAudit,
          expectedKind: WaveformKind.custom,
        ),
      );
      if (!content.isValid) {
        deleted.add(waveform.id);
        if (referencedIds.contains(waveform.id)) invalidated.add(waveform.id);
        diagnostics.add(
          CustomWaveformIntegrityDiagnostic(
            kind: CustomWaveformIntegrityDiagnosticKind.deletedInvalidContent,
            waveformId: waveform.id,
            channel: waveform.channel,
          ),
        );
        continue;
      }
      validCustoms[waveform.id] = waveform;
      validated[waveform.id] = ValidatedWaveformCandidate(
        waveform: waveform,
        contentValidation: content,
      );
    }

    for (final channel in WaveformChannel.values) {
      final officials = request.finalOfficialWaveforms
          .where((waveform) => waveform.channel == channel)
          .toList(growable: false);
      final officialCandidates = <ValidatedWaveformCandidate>[];
      for (final waveform in officials) {
        final content = _contentValidator.validate(
          WaveformContentValidationRequest(
            candidate: waveform,
            context: WaveformContentValidationContext.persistedAudit,
            expectedKind: WaveformKind.official,
          ),
        );
        if (content.isValid) {
          officialCandidates.add(
            ValidatedWaveformCandidate(
              waveform: waveform,
              contentValidation: content,
            ),
          );
        }
      }

      // Collection validation is deliberately run for every content-valid
      // custom candidate. The grouping below converts its persisted-audit
      // conflicts into deterministic survivor decisions.
      for (final candidate in validated.values.where(
        (item) => item.waveform.channel == channel,
      )) {
        _collectionValidator.validate(
          WaveformCollectionValidationRequest(
            candidate: candidate,
            channelWaveforms: [
              ...officialCandidates,
              ...validated.values.where(
                (item) => item.waveform.channel == channel,
              ),
            ],
            operation: WaveformCollectionValidationOperation.persistedAudit,
            selfId: candidate.waveform.id,
          ),
        );
      }

      _resolveCustomGroups(
        active: validCustoms,
        channel: channel,
        selectorKind: WaveformDuplicateConflictKind.waveformKey,
        groupKey: (waveform) => waveform.waveformKey.trim(),
        ignoreBlankKey: true,
        deleted: deleted,
        invalidated: invalidated,
        remaps: remaps,
        favoriteSlots: request.favoriteSlots,
        diagnostics: diagnostics,
        diagnosticKind:
            CustomWaveformIntegrityDiagnosticKind.deletedDuplicateWaveformKey,
      );

      final officialByName = {
        for (final waveform in officials) waveform.name.trim(): waveform,
      };
      for (final entry in officialByName.entries) {
        final collisions = validCustoms.values
            .where(
              (waveform) =>
                  waveform.channel == channel &&
                  waveform.name.trim() == entry.key,
            )
            .toList(growable: false);
        if (collisions.isEmpty) continue;
        final virtualOfficial = entry.value.copyWith(id: -1);
        final selection = _survivorSelector.select(
          WaveformDuplicateSurvivorSelectionRequest(
            conflictKind: WaveformDuplicateConflictKind.displayName,
            channel: channel,
            candidates: [
              WaveformDuplicateCandidate(
                waveform: virtualOfficial,
                priority:
                    WaveformDuplicateCandidatePriority
                        .authorityConfirmedOfficial,
              ),
              for (final waveform in collisions)
                WaveformDuplicateCandidate(waveform: waveform),
            ],
          ),
        );
        _recordResolution(
          selection: selection,
          survivor: virtualOfficial,
          discarded: collisions,
          favoriteSlots: request.favoriteSlots,
          deleted: deleted,
          invalidated: invalidated,
          remaps: remaps,
        );
        for (final waveform in collisions) {
          validCustoms.remove(waveform.id);
          diagnostics.add(
            CustomWaveformIntegrityDiagnostic(
              kind:
                  CustomWaveformIntegrityDiagnosticKind
                      .deletedDuplicateDisplayName,
              waveformId: waveform.id,
              channel: channel,
            ),
          );
        }
      }

      _resolveCustomGroups(
        active: validCustoms,
        channel: channel,
        selectorKind: WaveformDuplicateConflictKind.displayName,
        groupKey: (waveform) => waveform.name.trim(),
        ignoreBlankKey: false,
        deleted: deleted,
        invalidated: invalidated,
        remaps: remaps,
        favoriteSlots: request.favoriteSlots,
        diagnostics: diagnostics,
        diagnosticKind:
            CustomWaveformIntegrityDiagnosticKind.deletedDuplicateDisplayName,
      );
    }

    final limitExceeded = <WaveformChannel>{};
    final limit = request.customLimit;
    if (limit != null) {
      for (final channel in WaveformChannel.values) {
        if (validCustoms.values
                .where((item) => item.channel == channel)
                .length >
            limit) {
          limitExceeded.add(channel);
          diagnostics.add(
            CustomWaveformIntegrityDiagnostic(
              kind: CustomWaveformIntegrityDiagnosticKind.customLimitExceeded,
              channel: channel,
            ),
          );
        }
      }
    }

    return CustomWaveformIntegrityPlan(
      deleteWaveformIds: deleted,
      invalidateFavoriteSlotByWaveformId: invalidated,
      remapFavoriteSlotCandidates: remaps,
      customLimitExceededChannels: limitExceeded,
      diagnostics: diagnostics,
    );
  }

  void _resolveCustomGroups({
    required Map<int, Waveform> active,
    required WaveformChannel channel,
    required WaveformDuplicateConflictKind selectorKind,
    required String Function(Waveform waveform) groupKey,
    required bool ignoreBlankKey,
    required Set<int> deleted,
    required Set<int> invalidated,
    required List<FavoriteSlotRemapCandidate> remaps,
    required List<FavoriteSlot> favoriteSlots,
    required List<CustomWaveformIntegrityDiagnostic> diagnostics,
    required CustomWaveformIntegrityDiagnosticKind diagnosticKind,
  }) {
    final groups = <String, List<Waveform>>{};
    for (final waveform in active.values.where(
      (item) => item.channel == channel,
    )) {
      final key = groupKey(waveform);
      if (ignoreBlankKey && key.isEmpty) continue;
      groups.putIfAbsent(key, () => []).add(waveform);
    }
    for (final group in groups.values.where((items) => items.length > 1)) {
      final selection = _survivorSelector.select(
        WaveformDuplicateSurvivorSelectionRequest(
          conflictKind: selectorKind,
          channel: channel,
          candidates: [
            for (final waveform in group)
              WaveformDuplicateCandidate(waveform: waveform),
          ],
        ),
      );
      final survivor = active[selection.survivorId]!;
      final discarded = group.where((item) => item.id != survivor.id).toList();
      _recordResolution(
        selection: selection,
        survivor: survivor,
        discarded: discarded,
        favoriteSlots: favoriteSlots,
        deleted: deleted,
        invalidated: invalidated,
        remaps: remaps,
      );
      for (final waveform in discarded) {
        active.remove(waveform.id);
        diagnostics.add(
          CustomWaveformIntegrityDiagnostic(
            kind: diagnosticKind,
            waveformId: waveform.id,
            channel: channel,
          ),
        );
      }
    }
  }

  void _recordResolution({
    required WaveformDuplicateSurvivorSelection selection,
    required Waveform survivor,
    required List<Waveform> discarded,
    required List<FavoriteSlot> favoriteSlots,
    required Set<int> deleted,
    required Set<int> invalidated,
    required List<FavoriteSlotRemapCandidate> remaps,
  }) {
    final resolution = _resolutionPlanner.plan(
      WaveformDuplicateResolutionRequest(
        selection: selection,
        survivor: survivor,
        discarded: discarded,
        favoriteSlots: favoriteSlots,
      ),
    );
    deleted.addAll(resolution.deleteWaveformIds);
    invalidated.addAll(resolution.invalidateFavoriteSlotByWaveformId);
    remaps.addAll(resolution.remapCandidates);
  }
}
