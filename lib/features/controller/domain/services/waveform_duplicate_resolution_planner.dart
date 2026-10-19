import '../models/favorite_slot.dart';
import '../models/waveform.dart';
import 'favorite_slot_remap_candidate.dart';
import 'waveform_duplicate_survivor_selector.dart';

class WaveformDuplicateResolutionRequest {
  WaveformDuplicateResolutionRequest({
    required this.selection,
    required this.survivor,
    required Iterable<Waveform> discarded,
    required Iterable<FavoriteSlot> favoriteSlots,
  }) : discarded = List.unmodifiable(discarded),
       favoriteSlots = List.unmodifiable(favoriteSlots) {
    if (selection.survivorWaveformKey.trim().isEmpty ||
        survivor.waveformKey.trim().isEmpty ||
        survivor.waveformKey.trim() != selection.survivorWaveformKey) {
      throw ArgumentError.value(
        survivor,
        'survivor',
        'Must match selection.survivorWaveformKey.',
      );
    }
    final survivorId = selection.survivorId;
    if (survivorId != null && survivor.id != survivorId) {
      throw ArgumentError.value(
        survivor,
        'survivor',
        'Must match selection.survivorId.',
      );
    }
    if (survivorId == null && survivor.id > 0) {
      throw ArgumentError.value(
        survivor,
        'survivor',
        'A persisted survivor requires selection.survivorId.',
      );
    }
    final discardedIds = this.discarded.map((waveform) => waveform.id).toSet();
    if (this.discarded.any((waveform) => waveform.id <= 0) ||
        discardedIds.length != this.discarded.length ||
        !discardedIds.containsAll(selection.discardedIds) ||
        !selection.discardedIds.containsAll(discardedIds)) {
      throw ArgumentError.value(
        discarded,
        'discarded',
        'Must contain each persisted discarded waveform exactly once.',
      );
    }
    if (discardedIds.contains(survivor.id)) {
      throw ArgumentError.value(
        discarded,
        'discarded',
        'Must not contain the survivor.',
      );
    }
  }

  final WaveformDuplicateSurvivorSelection selection;
  final Waveform survivor;
  final List<Waveform> discarded;
  final List<FavoriteSlot> favoriteSlots;
}

class WaveformDuplicateResolutionPlan {
  WaveformDuplicateResolutionPlan({
    required Iterable<int> deleteWaveformIds,
    required Iterable<FavoriteSlotRemapCandidate> remapCandidates,
    required Iterable<int> invalidateFavoriteSlotByWaveformId,
  }) : deleteWaveformIds = Set.unmodifiable(deleteWaveformIds),
       remapCandidates = List.unmodifiable(remapCandidates),
       invalidateFavoriteSlotByWaveformId = Set.unmodifiable(
         invalidateFavoriteSlotByWaveformId,
       );

  final Set<int> deleteWaveformIds;
  final List<FavoriteSlotRemapCandidate> remapCandidates;
  final Set<int> invalidateFavoriteSlotByWaveformId;
}

/// Creates delete and safe remap candidates for an already-selected survivor.
///
/// It does not modify slots or choose between colliding target slots. The
/// final slot validator/normalizer remains responsible for that layout work.
class WaveformDuplicateResolutionPlanner {
  const WaveformDuplicateResolutionPlanner();

  WaveformDuplicateResolutionPlan plan(
    WaveformDuplicateResolutionRequest request,
  ) {
    final slotReferencedIds =
        request.favoriteSlots.map((slot) => slot.waveformId).toSet();
    final remaps = <FavoriteSlotRemapCandidate>[];
    final invalidatedIds = <int>{};

    for (final discarded in request.discarded) {
      if (!slotReferencedIds.contains(discarded.id)) continue;
      invalidatedIds.add(discarded.id);
      if (discarded.channel == request.survivor.channel) {
        remaps.add(
          FavoriteSlotRemapCandidate(
            sourceWaveformId: discarded.id,
            targetWaveformKey: request.selection.survivorWaveformKey,
            channel: request.survivor.channel,
          ),
        );
      }
    }

    return WaveformDuplicateResolutionPlan(
      deleteWaveformIds: request.selection.discardedIds,
      remapCandidates: remaps,
      invalidateFavoriteSlotByWaveformId: invalidatedIds,
    );
  }
}
