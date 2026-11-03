import 'favorite_slot.dart';
import 'waveform.dart';

/// One valid, non-empty controller slot and the waveform it may play.
class ResolvedFavoriteSlotPreset {
  const ResolvedFavoriteSlotPreset({
    required this.slot,
    required this.waveform,
  });

  final FavoriteSlot slot;
  final Waveform waveform;
}

/// The playable controller presets derived from the persisted favorite slots.
///
/// This is a read model only. It never performs initialization, remote sync,
/// or database writes; those responsibilities stay in the controller pipeline.
class ControllerPresetCandidates {
  ControllerPresetCandidates({
    required Iterable<ResolvedFavoriteSlotPreset> swingSlots,
    required Iterable<ResolvedFavoriteSlotPreset> vibrationSlots,
  }) : swingSlots = List.unmodifiable(swingSlots),
       vibrationSlots = List.unmodifiable(vibrationSlots);

  /// Ordered resolved slots for layout-aware consumers such as ControllerProductPage.
  final List<ResolvedFavoriteSlotPreset> swingSlots;
  final List<ResolvedFavoriteSlotPreset> vibrationSlots;

  /// Ordered playable waveforms for selection-only consumers.
  List<Waveform> get swing =>
      List.unmodifiable(swingSlots.map((preset) => preset.waveform));
  List<Waveform> get vibration =>
      List.unmodifiable(vibrationSlots.map((preset) => preset.waveform));

  List<Waveform> forChannel(WaveformChannel channel) => switch (channel) {
    WaveformChannel.swing => swing,
    WaveformChannel.vibration => vibration,
  };

  List<ResolvedFavoriteSlotPreset> resolvedForChannel(
    WaveformChannel channel,
  ) => switch (channel) {
    WaveformChannel.swing => swingSlots,
    WaveformChannel.vibration => vibrationSlots,
  };
}
