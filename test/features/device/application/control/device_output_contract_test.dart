import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';

void main() {
  group('device.output-contract', () {
    test('frame.preserves-logical-levels', () {
      final levels = <WaveformChannel, int>{WaveformChannel.swing: 40};
      final frame = DeviceSignalFrame(levels: levels, durationMs: 500);
      levels[WaveformChannel.swing] = 90;

      expect(frame.levelOf(WaveformChannel.swing), 40);
      expect(frame.levelOf(WaveformChannel.vibration), 0);
      expect(frame.durationMs, 500);
      expect(
        () => frame.levels[WaveformChannel.vibration] = 20,
        throwsA(anything),
      );
    });

    test('frame.empty-levels-is-idle', () {
      final frame = DeviceSignalFrame(levels: const {});

      expect(frame.isIdle, isTrue);
      expect(frame.levelOf(WaveformChannel.swing), 0);
      expect(frame.levelOf(WaveformChannel.vibration), 0);
    });

    test('submission.rejection-preserves-typed-status', () {
      final rejected = DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.grantRevoked,
        reason: 'session replaced',
      );

      expect(rejected.isAccepted, isFalse);
      expect(rejected.status, DeviceOutputSubmissionStatus.grantRevoked);
      expect(rejected.reason, 'session replaced');
      expect(
        () => DeviceOutputSubmissionResult.rejected(
          DeviceOutputSubmissionStatus.accepted,
        ),
        throwsArgumentError,
      );
    });
  });
}
