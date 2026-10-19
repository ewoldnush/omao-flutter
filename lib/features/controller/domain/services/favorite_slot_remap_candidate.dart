import '../models/waveform.dart';

/// A slot reference that can be redirected after waveform writes finish.
///
/// [targetWaveformKey] is stable across the transaction. In particular, it
/// also works when the target waveform has not been inserted yet and therefore
/// has no database id.
class FavoriteSlotRemapCandidate {
  const FavoriteSlotRemapCandidate({
    required this.sourceWaveformId,
    required this.targetWaveformKey,
    required this.channel,
  });

  final int sourceWaveformId;
  final String targetWaveformKey;
  final WaveformChannel channel;
}
