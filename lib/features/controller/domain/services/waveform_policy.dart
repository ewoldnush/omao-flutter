import '../models/waveform.dart';

/// Centralized presentation and mutation permissions for waveform ownership.
class WaveformPolicy {
  const WaveformPolicy._();

  static bool isOfficial(Waveform waveform) =>
      waveform.effectiveKind == WaveformKind.official;

  static bool canEdit(Waveform waveform) => !isOfficial(waveform);

  static bool canDelete(Waveform waveform) => !isOfficial(waveform);
}
