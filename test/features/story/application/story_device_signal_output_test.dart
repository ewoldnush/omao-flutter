import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_output_participant_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/story/application/services/story_device_signal_output.dart';

void main() {
  test(
    'story.output-participant.grant-revoke-and-session-replacement-scope-output',
    () async {
      final registry = DeviceOutputParticipantRegistry();
      addTearDown(registry.dispose);
      final output = StoryDeviceSignalOutput();
      registry.registerFactory(
        source: DeviceOutputParticipantSource.story,
        factory:
            (context) =>
                StoryOutputParticipant(output: output, context: context),
      );
      const first = DeviceSignalControlTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 1,
      );
      const replacement = DeviceSignalControlTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 2,
      );
      final firstPort = _RecordingOutputPort(first);
      final replacementPort = _RecordingOutputPort(replacement);
      registry
        ..attachTarget(first, outputPort: firstPort)
        ..attachTarget(replacement, outputPort: replacementPort);

      expect(
        (await output.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.swing: 40}),
        )).status,
        DeviceOutputSubmissionStatus.notAuthorized,
      );

      registry.grantTarget(first, DeviceOutputParticipantSource.story);
      final accepted = await output.submit(
        DeviceSignalFrame(
          levels: const {
            WaveformChannel.swing: 40,
            WaveformChannel.vibration: 25,
          },
          durationMs: 0x1234,
          delayMs: 100,
        ),
      );
      expect(accepted.isAccepted, isTrue);
      expect(firstPort.frames, hasLength(1));
      expect(firstPort.frames.single.durationMs, 0x1234);
      expect(firstPort.frames.single.delayMs, 100);
      expect(replacementPort.frames, isEmpty);

      registry.revokeTarget(first);
      await _flush();
      expect(firstPort.frames.last.isIdle, isTrue);
      expect(
        (await output.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.swing: 55}),
        )).status,
        DeviceOutputSubmissionStatus.notAuthorized,
      );

      registry
        ..detachTarget(first)
        ..grantTarget(replacement, DeviceOutputParticipantSource.story);
      final replacementResult = await output.submit(
        DeviceSignalFrame(levels: const {WaveformChannel.vibration: 60}),
      );
      expect(replacementResult.isAccepted, isTrue);
      expect(firstPort.frames.where((frame) => !frame.isIdle), hasLength(1));
      expect(replacementPort.frames, hasLength(1));
      expect(
        replacementPort.frames.single.levelOf(WaveformChannel.vibration),
        60,
      );
    },
  );
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

class _RecordingOutputPort implements DeviceSignalOutputPort {
  _RecordingOutputPort(this.target);

  @override
  final DeviceSignalControlTarget target;
  final frames = <DeviceSignalFrame>[];

  @override
  DeviceOutputHandle? handleFor(DeviceOutputProducerId producer) =>
      DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: target.logicalDeviceId,
        connectionSessionId: target.connectionSessionId,
      );

  @override
  Future<DeviceOutputSubmissionResult> submit({
    required DeviceOutputHandle handle,
    required DeviceSignalFrame frame,
  }) async {
    frames.add(frame);
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> stop({
    required DeviceOutputHandle handle,
  }) => submit(handle: handle, frame: DeviceSignalFrame(levels: const {}));
}
