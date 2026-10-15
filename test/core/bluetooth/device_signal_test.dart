import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';

void main() {
  group('core.bluetooth.device-signal', () {
    test('missing-output.defaults-to-idle', () {
      final signal = DeviceSignal(levels: const {DeviceSignalOutput.swing: 44});

      expect(signal.levelOf(DeviceSignalOutput.swing), 44);
      expect(signal.levelOf(DeviceSignalOutput.vibration), 0);
    });

    test('levels.normalizes-to-common-range', () {
      final signal = DeviceSignal(
        levels: const {
          DeviceSignalOutput.swing: -1,
          DeviceSignalOutput.vibration: 120,
        },
      );

      expect(signal.levelOf(DeviceSignalOutput.swing), 0);
      expect(signal.levelOf(DeviceSignalOutput.vibration), 100);
    });
  });
}
