import '../../domain/models/controller_preset_candidates.dart';

/// Read-model snapshot for MIO Controller candidates projected from the
/// MIO-scoped official catalog.
class MioControllerPresetCandidates {
  const MioControllerPresetCandidates({
    this.presets = const <ResolvedFavoriteSlotPreset>[],
  });

  final List<ResolvedFavoriteSlotPreset> presets;

  ResolvedFavoriteSlotPreset? findById(String? id) {
    if (id == null) return null;
    for (final preset in presets) {
      if (_idFor(preset) == id) return preset;
    }
    return null;
  }

  bool contains(String? id) => findById(id) != null;

  static String idFor(ResolvedFavoriteSlotPreset preset) => _idFor(preset);

  static String _idFor(ResolvedFavoriteSlotPreset preset) =>
      preset.waveform.officialKey ?? preset.waveform.waveformKey;
}
