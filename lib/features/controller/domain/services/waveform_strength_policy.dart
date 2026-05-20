import '../models/waveform.dart';

class WaveformStrengthPolicy {
  WaveformStrengthPolicy._();

  static const minimumRunningIntensity = 15;
  static const shutdownThreshold = 7;

  static int normalizeDesignedValue(int value) {
    final clamped = value.clamp(0, 100);
    if (clamped <= shutdownThreshold) {
      return 0;
    }
    if (clamped <= minimumRunningIntensity) {
      return minimumRunningIntensity;
    }
    return clamped;
  }

  static List<WaveformKeyframe> normalizeCustomKeyframes(
    List<WaveformKeyframe> keyframes,
  ) {
    return keyframes
        .map(
          (keyframe) =>
              keyframe.copyWith(value: normalizeDesignedValue(keyframe.value)),
        )
        .toList(growable: false);
  }

  static int applyStrengthMode({
    required int waveformValue,
    required int intensity,
  }) {
    final normalizedValue = normalizeDesignedValue(waveformValue);
    if (normalizedValue == 0 || intensity <= 0) {
      return 0;
    }

    final output = switch (intensity) {
      <= 33 =>
        minimumRunningIntensity +
            0.53 * (normalizedValue - minimumRunningIntensity),
      <= 66 =>
        minimumRunningIntensity +
            0.76 * (normalizedValue - minimumRunningIntensity),
      _ => normalizedValue.toDouble(),
    };
    return output.round().clamp(0, 100);
  }
}
