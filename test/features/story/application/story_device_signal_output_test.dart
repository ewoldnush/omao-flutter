import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/story/application/services/story_device_signal_output.dart';

void main() {
  test('story.output-grant.scopes-output-and-revocation', () async {
    final output = StoryDeviceSignalOutput();
    const first = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 1,
    );
    const replacement = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 2,
    );
    final firstSink = _RecordingOutput();
    final replacementSink = _RecordingOutput();

    expect(
      (await output.submit(
        DeviceSignalFrame(levels: const {WaveformChannel.swing: 40}),
      )).status,
      DeviceOutputSubmissionStatus.notAuthorized,
    );

    output.activate(_grant(first, firstSink));
    expect(
      (await output.submit(
        DeviceSignalFrame(levels: const {WaveformChannel.swing: 40}),
      )).isAccepted,
      isTrue,
    );
    expect(firstSink.frames, hasLength(1));

    await output.deactivate();
    expect(firstSink.idleCalls, 1);

    output.activate(_grant(replacement, replacementSink));
    await output.submit(
      DeviceSignalFrame(levels: const {WaveformChannel.vibration: 60}),
    );
    expect(firstSink.frames, hasLength(1));
    expect(
      replacementSink.frames.single.levelOf(WaveformChannel.vibration),
      60,
    );
  });
}

DeviceOutputGrant _grant(
  DeviceSignalControlTarget target,
  DeviceSignalOutput output,
) => DeviceOutputGrant.internal(
  id: DeviceOutputGrantId(),
  target: target,
  owner: DeviceOutputOwner.story,
  output: output,
);

class _RecordingOutput implements DeviceSignalOutput {
  final frames = <DeviceSignalFrame>[];
  var idleCalls = 0;

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    frames.add(frame);
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async {
    idleCalls++;
    return const DeviceOutputSubmissionResult.accepted();
  }
}
