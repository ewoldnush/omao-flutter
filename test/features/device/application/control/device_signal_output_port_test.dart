import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

void main() {
  test('device.output.frame.preserves-logical-levels', () {
    final levels = <WaveformChannel, int>{
      WaveformChannel.swing: 34,
      WaveformChannel.vibration: 89,
    };

    final frame = DeviceSignalFrame(levels: levels);
    levels[WaveformChannel.swing] = 1;

    expect(frame.levelOf(WaveformChannel.swing), 34);
    expect(frame.levelOf(WaveformChannel.vibration), 89);
    expect(frame.isIdle, isFalse);
    expect(
      () => frame.levels[WaveformChannel.swing] = 1,
      throwsUnsupportedError,
    );
  });

  test('device.output.frame.rejects-out-of-range-levels', () {
    expect(
      () => DeviceSignalFrame(
        levels: const <WaveformChannel, int>{WaveformChannel.swing: -1},
      ),
      throwsArgumentError,
    );
    expect(
      () => DeviceSignalFrame(
        levels: const <WaveformChannel, int>{WaveformChannel.vibration: 101},
      ),
      throwsArgumentError,
    );
  });

  test('device.output.frame.empty-levels.is-idle', () {
    final frame = DeviceSignalFrame(levels: const {});

    expect(frame.isIdle, isTrue);
    expect(frame.levelOf(WaveformChannel.swing), 0);
    expect(frame.levelOf(WaveformChannel.vibration), 0);
  });

  test('device.output.producer-id.trims-and-rejects-blank', () {
    final producer = DeviceOutputProducerId(' controller-preset ');

    expect(producer.value, 'controller-preset');
    expect(() => DeviceOutputProducerId('  '), throwsArgumentError);
  });

  test('device.output.handle.exposes-exact-session', () {
    final handle = DeviceOutputHandle(
      producer: DeviceOutputProducerId('controller-preset'),
      logicalDeviceId: 'mio-1',
      connectionSessionId: 7,
    );

    expect(handle.isValid, isTrue);
    expect(handle.producer, DeviceOutputProducerId('controller-preset'));
    expect(handle.logicalDeviceId, 'mio-1');
    expect(handle.connectionSessionId, 7);
  });

  test('device.output.handle.rejects-invalid-target', () {
    final producer = DeviceOutputProducerId('controller-preset');

    expect(
      () => DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: ' ',
        connectionSessionId: 7,
      ),
      throwsArgumentError,
    );
    expect(
      () => DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: 'mio-1',
        connectionSessionId: 0,
      ),
      throwsArgumentError,
    );
  });

  test('device.output.submission.preserves-typed-rejection', () {
    final result = DeviceOutputSubmissionResult.rejected(
      DeviceOutputSubmissionStatus.unsupportedChannel,
      reason: 'swingUnsupported',
    );

    expect(result.isAccepted, isFalse);
    expect(result.status, DeviceOutputSubmissionStatus.unsupportedChannel);
    expect(result.reason, 'swingUnsupported');
  });

  test('device.output.submission.rejects-accepted-as-failure', () {
    expect(
      () => DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.accepted,
      ),
      throwsArgumentError,
    );
    expect(const DeviceOutputSubmissionResult.accepted().isAccepted, isTrue);
  });
}
