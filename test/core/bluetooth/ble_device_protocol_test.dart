import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';

void main() {
  final protocol = BleDeviceProtocol();

  group('core.bluetooth.protocol', () {
    test('default-frame.encodes', () {
      final payload = protocol.encodeSignal(
        const BleSignal(swing: 26, vibration: 58, source: SignalSource.preset),
      );

      expect(payload, Uint8List.fromList([26, 58, 0, 200, 0]));
    });

    test('boundary-values.clamps', () {
      final payload = protocol.encodeTimedSignal(
        swing: -1,
        vibration: 101,
        durationMs: 70000,
        delayMs: 999,
      );

      expect(payload, Uint8List.fromList([0, 100, 255, 255, 100]));
    });

    test('timed-frame.decodes', () {
      final signal = protocol.decode(Uint8List.fromList([110, 30, 1, 44, 120]));

      expect(signal.swing, 100);
      expect(signal.vibration, 30);
      expect(signal.durationMs, 300);
      expect(signal.delayMs, 100);
      expect(signal.source, SignalSource.story);
    });

    test('short-frame.decodes-as-idle', () {
      final signal = protocol.decode(Uint8List(0));

      expect(
        signal,
        const BleSignal(swing: 0, vibration: 0, source: SignalSource.story),
      );
    });
  });
}
