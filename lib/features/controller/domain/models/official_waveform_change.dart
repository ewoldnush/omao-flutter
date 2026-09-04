import 'waveform.dart';

/// A validated catalog instruction. Creates and updates intentionally share
/// [upsert]: the stable [officialKey] determines whether a local row exists.
enum OfficialWaveformChangeType { upsert, delete }

class OfficialWaveformChange {
  OfficialWaveformChange.upsert(this.waveform)
    : type = OfficialWaveformChangeType.upsert,
      officialKey = waveform!.officialKey;

  const OfficialWaveformChange.delete(this.officialKey)
    : type = OfficialWaveformChangeType.delete,
      waveform = null;

  final OfficialWaveformChangeType type;
  final String? officialKey;
  final Waveform? waveform;
}
