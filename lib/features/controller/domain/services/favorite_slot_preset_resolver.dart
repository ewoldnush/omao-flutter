import '../models/controller_preset_candidates.dart';
import '../models/favorite_slot.dart';
import '../models/waveform.dart';
import 'waveform_content_validator.dart';

/// Resolves playable presets from the final favorite-slot layout.
///
/// Bad historical references are ignored here rather than repaired. Repair is
/// owned by initialization; this resolver remains safe for every read surface.
class FavoriteSlotPresetResolver {
  const FavoriteSlotPresetResolver({
    WaveformContentValidator contentValidator =
        const WaveformContentValidator(),
  }) : _contentValidator = contentValidator;

  final WaveformContentValidator _contentValidator;

  ControllerPresetCandidates resolve({
    required Iterable<Waveform> waveforms,
    required Iterable<FavoriteSlot> slots,
  }) {
    final waveformById = {
      for (final waveform in waveforms) waveform.id: waveform,
    };

    List<ResolvedFavoriteSlotPreset> resolveChannel(WaveformChannel channel) {
      final sortedSlots =
          slots.where((slot) => slot.channel == channel).toList()
            ..sort((left, right) {
              final page = left.page.compareTo(right.page);
              return page != 0 ? page : left.index.compareTo(right.index);
            });
      final result = <ResolvedFavoriteSlotPreset>[];
      final addedIds = <int>{};
      for (final slot in sortedSlots) {
        final waveform = waveformById[slot.waveformId];
        if (waveform == null ||
            waveform.channel != channel ||
            waveform.name.trim().isEmpty ||
            !_contentValidator
                .validate(
                  WaveformContentValidationRequest(
                    candidate: waveform,
                    // Official catalog entries retain the Authority timing
                    // contract (including a legacy non-zero first keyframe).
                    // Custom rows must satisfy the persisted user-data shape.
                    context:
                        waveform.effectiveKind == WaveformKind.official
                            ? WaveformContentValidationContext
                                .authorityCandidate
                            : WaveformContentValidationContext.persistedAudit,
                    expectedKind: waveform.effectiveKind,
                  ),
                )
                .isEligibleForFavoriteSlot ||
            !addedIds.add(waveform.id)) {
          continue;
        }
        result.add(ResolvedFavoriteSlotPreset(slot: slot, waveform: waveform));
      }
      return result;
    }

    return ControllerPresetCandidates(
      swingSlots: resolveChannel(WaveformChannel.swing),
      vibrationSlots: resolveChannel(WaveformChannel.vibration),
    );
  }
}
