import '../../core/devices/models/device_channel.dart';
import '../../features/device/application/control/device_control_actions.dart';
import '../../features/device/application/control/device_output_contract.dart';
import 'compat/device_session_capability_adapter.dart';
import 'unity_signal.dart';
import 'device_output_dispatch.dart';

sealed class DeviceExecutorCommand {
  const DeviceExecutorCommand();
}

/// A zero frame must be handled by the executor's idle barrier, not ignored.
final class DeviceExecutorIdle extends DeviceExecutorCommand {
  const DeviceExecutorIdle({required this.epoch, required this.receivedAtMs});
  final int epoch;
  final int receivedAtMs;
}

final class DeviceExecutorFrame extends DeviceExecutorCommand {
  const DeviceExecutorFrame({
    required this.frame,
    required this.receivedAtMs,
    required this.startAtMs,
    required this.endAtMs,
  });
  final DeviceSignalFrame frame;
  final int receivedAtMs;
  final int startAtMs;
  final int? endAtMs;
}

/// Resource for one exact grant and capability snapshot. Scheduling is D2–D5.
final class DeviceOutputExecutor {
  DeviceOutputExecutor({
    required this.grant,
    required this.capability,
  }) {
    if (grant.owner != DeviceOutputOwner.story ||
        grant.target.logicalDeviceId != capability.logicalDeviceId ||
        grant.target.connectionSessionId != capability.connectionSessionId) {
      throw ArgumentError('Executor grant and capability must match one story session');
    }
  }

  final DeviceOutputGrant grant;
  final UnityDeviceCapabilitySnapshot capability;
  bool _valid = true;
  bool _sequencerAttached = false;
  void Function()? _onInvalidated;
  void Function(DeviceOutputBranch)? _onBranch;
  void Function()? _onStop;
  int _idleEpoch = 0;
  DeviceExecutorIdle? _pendingIdle;
  int? _earliestIdleAtMs;

  bool get isUsable => _valid;
  bool get hasSequencer => _sequencerAttached;
  DeviceExecutorIdle? get pendingIdle => _pendingIdle;
  int? get earliestIdleAtMs => _earliestIdleAtMs;
  bool attachSequencer({required void Function() onInvalidated,
      required void Function(DeviceOutputBranch) onBranch, required void Function() onStop}) {
    if (!_valid || _sequencerAttached) return false;
    _sequencerAttached = true;
    _onInvalidated = onInvalidated;
    _onBranch = onBranch;
    _onStop = onStop;
    return true;
  }
  void invalidate() {
    if (!_valid) return;
    _valid = false;
    _pendingIdle = null;
    _earliestIdleAtMs = null;
    final callback = _onInvalidated;
    _onInvalidated = null;
    _onBranch = null;
    _onStop = null;
    callback?.call();
  }

  void enqueue(DeviceOutputBranch branch) {
    if (_valid) _onBranch?.call(branch);
  }

  void requestStop(int receivedAtMs) {
    if (!_valid) return;
    registerIdle(receivedAtMs);
    _onStop?.call();
  }

  /// Registers a local stop boundary synchronously; D4 owns its Device idle.
  DeviceExecutorIdle registerIdle(int receivedAtMs) {
    if (!_valid || receivedAtMs < 0) throw StateError('Invalid executor stop');
    final idle = DeviceExecutorIdle(epoch: ++_idleEpoch, receivedAtMs: receivedAtMs);
    if (_earliestIdleAtMs == null || receivedAtMs < _earliestIdleAtMs!) {
      _earliestIdleAtMs = receivedAtMs;
    }
    _pendingIdle = idle;
    return idle;
  }

  /// Called only after the exact executor's in-flight idle was accepted.
  /// No submit can have started while that idle occupied the serial slot.
  void completeIdle() {
    if (_valid) {
      _pendingIdle = null;
      _earliestIdleAtMs = null;
    }
  }

  /// Does not invoke Device: timing and idle ordering belong to D2–D5.
  DeviceExecutorCommand? project(UnitySignal signal) {
    if (!_valid) return null;
    final levels = <WaveformChannel, int>{};
    if (capability.supportedChannels.contains(WaveformChannel.swing)) {
      levels[WaveformChannel.swing] = signal.swing;
    }
    if (capability.supportedChannels.contains(WaveformChannel.vibration)) {
      levels[WaveformChannel.vibration] = signal.vibration;
    }
    if (levels.values.every((value) => value == 0)) {
      return registerIdle(signal.receivedAtMs);
    }
    return DeviceExecutorFrame(
      frame: DeviceSignalFrame(levels: levels, delayMs: 0),
      receivedAtMs: signal.receivedAtMs,
      startAtMs: signal.startAtMs,
      endAtMs: signal.endAtMs,
    );
  }
}
