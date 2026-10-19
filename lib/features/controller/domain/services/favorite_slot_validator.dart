import '../models/favorite_slot.dart';
import '../models/waveform.dart';
import 'favorite_slot_normalizer.dart' show FavoriteSlotPlan;

/// Minimal immutable waveform metadata needed to validate a slot reference.
class FavoriteSlotEligibleWaveform {
  const FavoriteSlotEligibleWaveform({
    required this.id,
    required this.waveformKey,
    required this.channel,
  });

  final int id;
  final String waveformKey;
  final WaveformChannel channel;
}

class FavoriteSlotValidationRequest {
  FavoriteSlotValidationRequest({
    required Iterable<FavoriteSlot> candidateSlots,
    required Iterable<FavoriteSlotEligibleWaveform> eligibleWaveforms,
    required this.pageCount,
    required this.slotsPerPage,
  }) : candidateSlots = List.unmodifiable(candidateSlots),
       eligibleWaveforms = _indexEligibleWaveforms(eligibleWaveforms) {
    if (pageCount <= 0 || slotsPerPage <= 0) {
      throw ArgumentError.value(
        '$pageCount x $slotsPerPage',
        'pageCount/slotsPerPage',
        'must both be greater than zero',
      );
    }
  }

  final List<FavoriteSlot> candidateSlots;
  final Map<int, FavoriteSlotEligibleWaveform> eligibleWaveforms;
  final int pageCount;
  final int slotsPerPage;
}

enum FavoriteSlotValidationReason {
  pageOutOfRange,
  indexOutOfRange,
  waveformMissing,
  waveformChannelMismatch,
  duplicatePosition,
  duplicateWaveform,
}

class FavoriteSlotInvalidCandidate {
  FavoriteSlotInvalidCandidate({
    required this.slot,
    required Iterable<FavoriteSlotValidationReason> reasons,
  }) : reasons = Set.unmodifiable(reasons);

  final FavoriteSlot slot;
  final Set<FavoriteSlotValidationReason> reasons;
}

class FavoriteSlotValidationResult {
  FavoriteSlotValidationResult({
    required Iterable<FavoriteSlot> validSlots,
    required Iterable<FavoriteSlotInvalidCandidate> invalidCandidates,
  }) : validSlots = List.unmodifiable(validSlots),
       invalidCandidates = List.unmodifiable(invalidCandidates);

  final List<FavoriteSlot> validSlots;
  final List<FavoriteSlotInvalidCandidate> invalidCandidates;
}

/// Validates a normalized final plan immediately before persistence.
class FavoriteSlotPlanValidationRequest {
  FavoriteSlotPlanValidationRequest({
    required this.plan,
    required Iterable<FavoriteSlotEligibleWaveform> eligibleWaveforms,
    required this.pageCount,
    required this.slotsPerPage,
  }) : eligibleWaveforms = _indexEligibleWaveforms(eligibleWaveforms) {
    if (pageCount <= 0 || slotsPerPage <= 0) {
      throw ArgumentError('pageCount and slotsPerPage must both be positive');
    }
  }

  final FavoriteSlotPlan plan;
  final Map<int, FavoriteSlotEligibleWaveform> eligibleWaveforms;
  final int pageCount;
  final int slotsPerPage;
}

class FavoriteSlotPlanValidationResult {
  FavoriteSlotPlanValidationResult({
    required this.plan,
    required Iterable<FavoriteSlotInvalidCandidate> violations,
  }) : violations = List.unmodifiable(violations);

  final FavoriteSlotPlan plan;
  final List<FavoriteSlotInvalidCandidate> violations;
  bool get isValid => violations.isEmpty;
}

/// Validates a raw favorite-slot snapshot against final eligible waveforms.
///
/// This class neither reads nor writes storage and never chooses a survivor
/// from a duplicate group. All colliding input slots are reported as invalid.
class FavoriteSlotValidator {
  const FavoriteSlotValidator();

  /// The final gate before [FavoriteSlotPlan] is persisted. It intentionally
  /// reuses the raw structural rules but never chooses or rewrites slots.
  FavoriteSlotPlanValidationResult validatePlan(
    FavoriteSlotPlanValidationRequest request,
  ) {
    final result = validate(
      FavoriteSlotValidationRequest(
        candidateSlots: request.plan.slots,
        eligibleWaveforms: request.eligibleWaveforms.values,
        pageCount: request.pageCount,
        slotsPerPage: request.slotsPerPage,
      ),
    );
    final wrongChannel = [
      for (final slot in request.plan.slots)
        if (slot.channel != request.plan.channel)
          FavoriteSlotInvalidCandidate(
            slot: slot,
            reasons: const {
              FavoriteSlotValidationReason.waveformChannelMismatch,
            },
          ),
    ];
    return FavoriteSlotPlanValidationResult(
      plan: request.plan,
      violations: [...result.invalidCandidates, ...wrongChannel],
    );
  }

  FavoriteSlotValidationResult validate(FavoriteSlotValidationRequest request) {
    final reasonsByIndex = List<Set<FavoriteSlotValidationReason>>.generate(
      request.candidateSlots.length,
      (_) => <FavoriteSlotValidationReason>{},
    );
    final indicesByPosition = <(WaveformChannel, int, int), List<int>>{};
    final indicesByWaveformId = <int, List<int>>{};

    for (var index = 0; index < request.candidateSlots.length; index++) {
      final slot = request.candidateSlots[index];
      final reasons = reasonsByIndex[index];
      if (slot.page < 0 || slot.page >= request.pageCount) {
        reasons.add(FavoriteSlotValidationReason.pageOutOfRange);
      }
      if (slot.index < 0 || slot.index >= request.slotsPerPage) {
        reasons.add(FavoriteSlotValidationReason.indexOutOfRange);
      }

      final waveform = request.eligibleWaveforms[slot.waveformId];
      if (waveform == null) {
        reasons.add(FavoriteSlotValidationReason.waveformMissing);
      } else if (waveform.channel != slot.channel) {
        reasons.add(FavoriteSlotValidationReason.waveformChannelMismatch);
      }

      final position = (slot.channel, slot.page, slot.index);
      (indicesByPosition[position] ??= []).add(index);
      (indicesByWaveformId[slot.waveformId] ??= []).add(index);
    }

    for (final indices in indicesByPosition.values) {
      if (indices.length > 1) {
        for (final index in indices) {
          reasonsByIndex[index].add(
            FavoriteSlotValidationReason.duplicatePosition,
          );
        }
      }
    }
    for (final indices in indicesByWaveformId.values) {
      if (indices.length > 1) {
        for (final index in indices) {
          reasonsByIndex[index].add(
            FavoriteSlotValidationReason.duplicateWaveform,
          );
        }
      }
    }

    final validSlots = <FavoriteSlot>[];
    final invalidCandidates = <FavoriteSlotInvalidCandidate>[];
    for (var index = 0; index < request.candidateSlots.length; index++) {
      final slot = request.candidateSlots[index];
      final reasons = reasonsByIndex[index];
      if (reasons.isEmpty) {
        validSlots.add(slot);
      } else {
        invalidCandidates.add(
          FavoriteSlotInvalidCandidate(slot: slot, reasons: reasons),
        );
      }
    }
    return FavoriteSlotValidationResult(
      validSlots: validSlots,
      invalidCandidates: invalidCandidates,
    );
  }
}

Map<int, FavoriteSlotEligibleWaveform> _indexEligibleWaveforms(
  Iterable<FavoriteSlotEligibleWaveform> waveforms,
) {
  final index = <int, FavoriteSlotEligibleWaveform>{};
  for (final waveform in waveforms) {
    if (index.containsKey(waveform.id)) {
      throw ArgumentError.value(
        waveform.id,
        'eligibleWaveforms',
        'must not contain duplicate waveform ids',
      );
    }
    index[waveform.id] = waveform;
  }
  return Map.unmodifiable(index);
}
