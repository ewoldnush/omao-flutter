import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/device_output_dispatch.dart';
import 'package:omao_app/bridges/unity_device/device_output_executor.dart';
import 'package:omao_app/bridges/unity_device/unity_output_binding.dart';
import 'package:omao_app/bridges/unity_device/unity_signal.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';

final class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

({UnityOutputBinding binding, DeviceOutputExecutor executor}) _device(
    String id, int session, Set<WaveformChannel> channels) {
  final grant = DeviceOutputGrant.internal(
    id: DeviceOutputGrantId(),
    target: DeviceSignalControlTarget(logicalDeviceId: id, connectionSessionId: session),
    owner: DeviceOutputOwner.story,
    output: _Output(),
  );
  return (
    binding: UnityOutputBinding(playbackGeneration: 1, grant: grant),
    executor: DeviceOutputExecutor(grant: grant, capability: UnityDeviceCapabilitySnapshot(
      logicalDeviceId: id, connectionSessionId: session, capabilityVersion: 1,
      supportedChannels: channels,
    )),
  );
}

void main() {
  test('bridge.dispatch.scope.never-expands-after-ingress', () {
    final first = _device('a', 1, {WaveformChannel.swing});
    final second = _device('b', 1, {WaveformChannel.vibration});
    final bindings = [first.binding];
    final executors = {first.binding.grant.id: first.executor};
    final snapshot = UnityOutputBindingSnapshot(dartReceivedAtMs: 100, bindings: bindings);
    final dispatch = DeviceOutputDispatch.capture(
      signal: UnitySignal.parse({'swing': 70, 'vibration': 40}, 100)!,
      snapshot: snapshot, executors: executors, isCurrent: (_) => true,
    );
    bindings.add(second.binding);
    executors[second.binding.grant.id] = second.executor;
    expect(dispatch.branches, hasLength(1));
    expect(dispatch.branches.single.binding, same(first.binding));
    expect(() => dispatch.branches.clear(), throwsUnsupportedError);
    final frame = dispatch.branches.single.command as DeviceExecutorFrame;
    expect(frame.frame.levels, {WaveformChannel.swing: 70});
  });

  test('bridge.dispatch.frame.rechecks-fixed-binding-and-window', () {
    final old = _device('a', 1, {WaveformChannel.swing});
    final newer = _device('a', 2, {WaveformChannel.swing});
    final active = <UnityOutputBinding>{old.binding};
    final dispatch = DeviceOutputDispatch.capture(
      signal: UnitySignal.parse({'swing': 50, 'delayMs': 20, 'durationMs': 30}, 100)!,
      snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: 100, bindings: [old.binding]),
      executors: {old.binding.grant.id: old.executor}, isCurrent: active.contains,
    );
    final branch = dispatch.branches.single;
    expect(branch.frameEligibility(nowMs: 119, isCurrent: active.contains), DeviceFrameEligibility.waiting);
    expect(branch.frameEligibility(nowMs: 120, isCurrent: active.contains), DeviceFrameEligibility.ready);
    expect(branch.frameEligibility(nowMs: 150, isCurrent: active.contains), DeviceFrameEligibility.expired);
    final frame = branch.command as DeviceExecutorFrame;
    expect(frame.frame.durationMs, isNull);
    expect(frame.frame.delayMs, 0);
    active..clear()..add(newer.binding);
    expect(branch.frameEligibility(nowMs: 125, isCurrent: active.contains), DeviceFrameEligibility.invalid);
    expect(branch.binding, same(old.binding));
  });

  test('bridge.dispatch.queued-scope.drops-only-invalid-branch', () {
    final first = _device('a', 1, {WaveformChannel.swing});
    final second = _device('b', 1, {WaveformChannel.swing});
    final replacement = _device('a', 2, {WaveformChannel.swing});
    final active = <UnityOutputBinding>{first.binding, second.binding};
    final dispatch = DeviceOutputDispatch.capture(
      signal: UnitySignal.parse({'swing': 30, 'delayMs': 20, 'durationMs': 30}, 100)!,
      snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: 100, bindings: active),
      executors: {first.binding.grant.id: first.executor, second.binding.grant.id: second.executor},
      isCurrent: active.contains,
    );
    active..remove(first.binding)..add(replacement.binding);
    expect(dispatch.branches, hasLength(2));
    expect(dispatch.branches.first.frameEligibility(nowMs: 120, isCurrent: active.contains),
      DeviceFrameEligibility.invalid);
    expect(dispatch.branches.last.frameEligibility(nowMs: 120, isCurrent: active.contains),
      DeviceFrameEligibility.ready);
    expect(dispatch.branches.map((branch) => branch.binding), isNot(contains(replacement.binding)));
    expect(dispatch.branches.last.frameEligibility(nowMs: 150, isCurrent: active.contains),
      DeviceFrameEligibility.expired);
  });

  test('bridge.dispatch.idle.registers-per-fixed-executor', () {
    final first = _device('a', 1, {WaveformChannel.swing});
    final second = _device('b', 1, {WaveformChannel.vibration});
    final dispatch = DeviceOutputDispatch.capture(
      signal: UnitySignal.parse({'vibration': 30}, 10)!,
      snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: 10, bindings: [first.binding, second.binding]),
      executors: {first.binding.grant.id: first.executor, second.binding.grant.id: second.executor},
      isCurrent: (_) => true,
    );
    expect(dispatch.branches.first.command, isA<DeviceExecutorIdle>());
    expect(first.executor.pendingIdle, same(dispatch.branches.first.command));
    expect(dispatch.branches.last.command, isA<DeviceExecutorFrame>());
    expect(second.executor.pendingIdle, isNull);
  });

  test('bridge.dispatch.ingress.rejects-mismatched-time', () {
    expect(() => DeviceOutputDispatch.capture(
      signal: UnitySignal.parse({'swing': 1}, 10)!,
      snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: 11, bindings: []),
      executors: {}, isCurrent: (_) => true,
    ), throwsArgumentError);
  });
}
