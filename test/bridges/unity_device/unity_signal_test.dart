import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_signal.dart';

void main() {
  test('bridge.signal.deadline-overflow.is-rejected', () {
    const maxInt = 0x7fffffffffffffff;
    expect(UnitySignal.parse({'delayMs': 1}, maxInt), isNull);
    expect(UnitySignal.parse({'durationMs': 2}, maxInt - 1), isNull);
    expect(UnitySignal.parse({}, -1), isNull);
  });
  test('bridge.signal.aliases.preserve-original-window', () {
    final signal =
        UnitySignal.parse({
          'swing': 150,
          'vibration': -5,
          'signalDurationMs': '30',
          'signalDelayMs': 20,
        }, 100)!;
    expect(signal.swing, 100);
    expect(signal.vibration, 0);
    expect(signal.startAtMs, 120);
    expect(signal.endAtMs, 150);
  });

  test('bridge.signal.invalid-timing.is-rejected', () {
    for (final data in [
      {'durationMs': 0},
      {'durationMs': 'bad'},
      {'delayMs': -1},
      {'delayMs': true},
      {'swing': 'bad'},
    ]) {
      expect(UnitySignal.parse(data, 0), isNull);
    }
    final empty = UnitySignal.parse({}, 4)!;
    expect(empty.swing, 0);
    expect(empty.vibration, 0);
    expect(empty.endAtMs, isNull);
  });
}
