import '../../domain/models/controller_preset_candidates.dart';
import '../../domain/models/favorite_slot.dart';
import '../../domain/models/waveform.dart';

/// Read-model snapshot for MIO Controller candidates projected from the
/// MIO-scoped official catalog.
///
/// [revision] is monotonic within a Controller provider container. Consumers
/// can reject late candidate snapshots without coupling to storage or BLE.
class MioControllerPresetCandidates {
  const MioControllerPresetCandidates({
    this.revision = 0,
    this.presets = const <ResolvedFavoriteSlotPreset>[],
  });

  final int revision;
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

/// Safe product seed used before the MIO scoped catalog publishes its first
/// successful read. Production initialization replaces this snapshot with the
/// scoped official rows; it is not a second preset entity/model.
final mioControllerPresetCandidates = MioControllerPresetCandidates(
  presets: [
    _seed('mio.suction.default', '默认吮吸', 0),
    _seed('mio.suction.rhythm', '律动吮吸', 1),
  ],
);

ResolvedFavoriteSlotPreset _seed(String key, String name, int index) {
  final waveform = Waveform(
    id: 0,
    waveformKey: key,
    officialKey: key,
    name: name,
    channel: WaveformChannel.vibration,
  );
  return ResolvedFavoriteSlotPreset(
    slot: FavoriteSlot(
      channel: WaveformChannel.vibration,
      page: 0,
      index: index,
      waveformId: 0,
    ),
    waveform: waveform,
  );
}
