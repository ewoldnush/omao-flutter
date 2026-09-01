import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';

void main() {
  final protocol = BleDeviceProtocol();

  test('current boundary intensities retain byte-for-byte encoding', () {
    const boundaries = [0, 1, 2, 3, 7, 8, 14, 15, 16, 33, 66, 100];

    for (final value in boundaries) {
      final payload = protocol.encodeSignal(
        BleSignal(swing: value, vibration: value, source: SignalSource.preset),
      );
      expect(payload, [value, value, 0, 200, 0], reason: 'boundary=$value');
    }
  });

  test('story timing fields retain byte-for-byte encoding', () {
    final payload = protocol.encodeSignal(
      const BleSignal(
        swing: 14,
        vibration: 15,
        source: SignalSource.story,
        durationMs: 0x1234,
        delayMs: 100,
      ),
    );

    expect(payload, [14, 15, 0x12, 0x34, 100]);
  });
}
