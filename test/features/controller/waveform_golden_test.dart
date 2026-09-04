import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/waveform_strength_policy.dart';

void main() {
  test('custom waveform storage fields retain exact JSON round trip', () {
    const waveform = Waveform(
      id: 42,
      name: 'golden',
      channel: WaveformChannel.vibration,
      durationMs: 1600,
      signalIntervalMs: 200,
      signalDelayMs: 17,
      isBuiltIn: false,
      keyframes: [
        WaveformKeyframe(timeMs: 0, value: 1),
        WaveformKeyframe(timeMs: 200, value: 7),
        WaveformKeyframe(timeMs: 400, value: 8),
        WaveformKeyframe(timeMs: 600, value: 14),
        WaveformKeyframe(timeMs: 800, value: 15),
        WaveformKeyframe(timeMs: 1000, value: 16),
        WaveformKeyframe(timeMs: 1200, value: 100),
      ],
    );

    final json = jsonDecode(jsonEncode(waveform)) as Map<String, dynamic>;
    expect(Waveform.fromJson(json), waveform);
    expect(json['durationMs'], 1600);
    expect(json['signalIntervalMs'], 200);
    expect(json['signalDelayMs'], 17);
    expect((json['keyframes'] as List<Object?>).length, 7);
  });

  test('designed-value boundary normalization remains unchanged', () {
    const values = [0, 1, 2, 3, 7, 8, 14, 15, 16, 33, 66, 100];
    const expected = [0, 0, 0, 0, 0, 15, 15, 15, 16, 33, 66, 100];

    expect(values.map(WaveformStrengthPolicy.normalizeDesignedValue), expected);
  });

  test('weak medium strong formulas and rounding remain unchanged', () {
    const waveformValues = [8, 15, 16, 33, 66, 100];

    expect(
      waveformValues.map(
        (value) => WaveformStrengthPolicy.applyStrengthMode(
          waveformValue: value,
          intensity: 33,
        ),
      ),
      [15, 15, 16, 25, 42, 60],
    );
    expect(
      waveformValues.map(
        (value) => WaveformStrengthPolicy.applyStrengthMode(
          waveformValue: value,
          intensity: 66,
        ),
      ),
      [15, 15, 16, 29, 54, 80],
    );
    expect(
      waveformValues.map(
        (value) => WaveformStrengthPolicy.applyStrengthMode(
          waveformValue: value,
          intensity: 100,
        ),
      ),
      [15, 15, 16, 33, 66, 100],
    );
  });
}
