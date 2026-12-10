import '../../features/device/application/control/device_control_actions.dart';
import 'device_output_executor.dart';
import 'unity_output_binding.dart';
import 'unity_signal.dart';

enum DeviceFrameEligibility { ready, waiting, expired, invalid }

/// One branch fixed at ingress; it never looks up a replacement executor.
final class DeviceOutputBranch {
  const DeviceOutputBranch._({
    required this.binding,
    required this.executor,
    required this.command,
  });

  final UnityOutputBinding binding;
  final DeviceOutputExecutor executor;
  final DeviceExecutorCommand command;

  /// D3 calls this immediately before a nonzero Device submission. Idle has a
  /// separate exact-grant barrier and is not invalidated just by a new G.
  DeviceFrameEligibility frameEligibility({
    required int nowMs,
    required bool Function(UnityOutputBinding binding) isCurrent,
  }) {
    final frame = command;
    if (frame is! DeviceExecutorFrame || nowMs < 0 || !executor.isUsable ||
        !identical(executor.grant.id, binding.grant.id) ||
        executor.grant.target != binding.grant.target || !isCurrent(binding)) {
      return DeviceFrameEligibility.invalid;
    }
    if (frame.endAtMs != null && nowMs >= frame.endAtMs!) {
      return DeviceFrameEligibility.expired;
    }
    if (nowMs < frame.startAtMs) return DeviceFrameEligibility.waiting;
    return DeviceFrameEligibility.ready;
  }
}

/// The complete immutable target scope for one received signal.
final class DeviceOutputDispatch {
  DeviceOutputDispatch._(this.receivedAtMs, Iterable<DeviceOutputBranch> branches)
      : branches = List.unmodifiable(branches);

  final int receivedAtMs;
  final List<DeviceOutputBranch> branches;

  /// Performs target selection and per-device projection synchronously.
  /// Later changes to [executors] or the active set never extend this result.
  static DeviceOutputDispatch capture({
    required UnitySignal signal,
    required UnityOutputBindingSnapshot snapshot,
    required Map<DeviceOutputGrantId, DeviceOutputExecutor> executors,
    required bool Function(UnityOutputBinding binding) isCurrent,
  }) {
    if (signal.receivedAtMs != snapshot.dartReceivedAtMs) {
      throw ArgumentError('Signal and binding snapshot must share ingress time');
    }
    final branches = <DeviceOutputBranch>[];
    final selectedGrantIds = <DeviceOutputGrantId>{};
    for (final binding in snapshot.bindings) {
      final executor = executors[binding.grant.id];
      if (executor == null || !executor.isUsable || !isCurrent(binding) ||
          !identical(executor.grant.id, binding.grant.id) ||
          executor.grant.target != binding.grant.target) continue;
      if (!selectedGrantIds.add(binding.grant.id)) continue;
      final command = executor.project(signal);
      if (command != null) {
        branches.add(DeviceOutputBranch._(
          binding: binding,
          executor: executor,
          command: command,
        ));
      }
    }
    return DeviceOutputDispatch._(signal.receivedAtMs, branches);
  }
}
