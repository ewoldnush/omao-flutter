import 'dart:async';

import '../../features/device/application/control/device_output_contract.dart';
import 'device_output_dispatch.dart';
import 'device_output_executor.dart';
import 'device_cleanup_tracker.dart';
import 'unity_output_binding.dart';


/// Serializes submit and idle for one exact executor. Failure cleanup is D5.
final class DeviceOutputSequencer {
  DeviceOutputSequencer({
    required this.executor,
    required this.cleanupTracker,
    required this.nowMs,
    required this.isCurrent,
    required this.onResult,
    required this.onIdleRequired,
    required this.onFailure,
    this.onIdleResult,
    this.stopTimeout = const Duration(seconds: 2),
    this.submitTimeout = const Duration(seconds: 2),
    this.scheduleTimer = Timer.new,
    void Function(void Function())? dispatch,
  }) : dispatch = dispatch ?? cleanupTracker.dispatch {
    if (stopTimeout.inMilliseconds <= 0 || submitTimeout.inMilliseconds <= 0) {
      throw ArgumentError('Invalid executor timeout');
    }
    if (cleanupTracker.isIsolated(executor.grant.target)) {
      throw StateError('Device session has unresolved cleanup');
    }
    if (!executor.attachSequencer(
      onInvalidated: _onExecutorInvalidated,
      onBranch: enqueue,
      onStop: _onExternalStop,
    )) {
      throw StateError('Executor already has a sequencer or is invalid');
    }
  }

  final DeviceOutputExecutor executor;
  final DeviceCleanupTracker cleanupTracker;
  final int Function() nowMs;
  final bool Function(UnityOutputBinding binding) isCurrent;
  final void Function(DeviceOutputBranch branch, DeviceOutputSubmissionResult result) onResult;
  final void Function(DeviceExecutorIdle idle) onIdleRequired;
  final void Function(Object error, StackTrace stackTrace) onFailure;
  final void Function(DeviceExecutorIdle idle, DeviceOutputSubmissionResult result)? onIdleResult;
  final Duration stopTimeout;
  final Duration submitTimeout;
  final Timer Function(Duration duration, void Function() callback) scheduleTimer;
  final void Function(void Function()) dispatch;
  DeviceOutputBranch? _candidate;
  DeviceOutputBranch? _inFlight;
  int? _activeEndMs;
  UnityOutputBinding? _activeBinding;
  DeviceExecutorIdle? _idleInFlight;
  int? _stopDeadlineMs;
  Timer? _stopTimer;
  Timer? _submitTimer;
  int? _submitDeadlineMs;
  Timer? _timer;
  bool _disposed = false;
  bool _isolated = false;

  void _onExecutorInvalidated() {
    _candidate = null;
    _timer?.cancel();
    _stopTimer?.cancel();
    _submitTimer?.cancel();
  }

  void _onExternalStop() {
    _candidate = null;
    _drain();
  }

  /// Replaces only work not yet submitted. A stop clears earlier candidates.
  void enqueue(DeviceOutputBranch branch) {
    if (_disposed || !identical(branch.executor, executor) || !executor.isUsable) return;
    if (branch.command is DeviceExecutorIdle) {
      _candidate = null;
      _registerStopBudget(branch.command as DeviceExecutorIdle);
    } else {
      _candidate = branch;
      final frame = branch.command as DeviceExecutorFrame;
      if (frame.startAtMs > frame.receivedAtMs &&
          (_activeBinding != null || _inFlight != null) && executor.pendingIdle == null) {
        final activeEnd = _activeEndMs;
        final stopAt = _inFlight == null && activeEnd != null && activeEnd < frame.receivedAtMs
            ? activeEnd : frame.receivedAtMs;
        _registerStopBudget(executor.registerIdle(stopAt));
      }
    }
    _drain();
  }

  void _drain() {
    if (_disposed || !executor.isUsable) return;
    _timer?.cancel();
    _timer = null;
    var pendingIdle = executor.pendingIdle;
    final activeEnd = _activeEndMs;
    if (pendingIdle != null && _inFlight == null && activeEnd != null &&
        nowMs() >= activeEnd && activeEnd < (executor.earliestIdleAtMs ?? activeEnd)) {
      pendingIdle = executor.registerIdle(activeEnd);
    }
    if (pendingIdle != null) {
      _registerStopBudget(pendingIdle);
      if (_stopDeadlineMs != null && nowMs() >= _stopDeadlineMs!) {
        _stopTimedOut();
        return;
      }
      if (_inFlight == null && _idleInFlight == null) _submitIdle(pendingIdle);
      return;
    }
    // An in-flight replacement may supersede an expiring active frame. Its
    // result must be observed before deciding whether the old frame expired.
    if (_inFlight != null) return;
    final now = nowMs();
    final end = _activeEndMs;
    if (end != null && now >= end) {
      if (_activeBinding == null) {
        _candidate = null;
        executor.invalidate();
        return;
      }
      _activeEndMs = null;
      _activeBinding = null;
      if (executor.pendingIdle == null) executor.registerIdle(end);
    }
    final idle = executor.pendingIdle;
    if (idle != null) {
      _registerStopBudget(idle);
      if (now >= _stopDeadlineMs!) {
        _stopTimedOut();
      } else {
        _submitIdle(idle);
      }
      return;
    }
    final candidate = _candidate;
    if (candidate != null) {
      switch (candidate.frameEligibility(nowMs: now, isCurrent: isCurrent)) {
        case DeviceFrameEligibility.invalid:
        case DeviceFrameEligibility.expired:
          _candidate = null;
          break;
        case DeviceFrameEligibility.waiting:
          final frame = candidate.command as DeviceExecutorFrame;
          if (_activeBinding != null && frame.startAtMs > frame.receivedAtMs) {
            final stop = executor.registerIdle(frame.receivedAtMs);
            _registerStopBudget(stop);
            if (now >= _stopDeadlineMs!) {
              _stopTimedOut();
            } else {
              _submitIdle(stop);
            }
            return;
          }
          break;
        case DeviceFrameEligibility.ready:
          _candidate = null;
          _submit(candidate);
          return;
      }
    }
    _scheduleNext(now);
  }

  void _submit(DeviceOutputBranch branch) {
    final frame = (branch.command as DeviceExecutorFrame).frame;
    _inFlight = branch;
    _submitDeadlineMs = nowMs() + submitTimeout.inMilliseconds;
    _submitTimer = scheduleTimer(submitTimeout, () => dispatch(() => _submitTimedOut(branch)));
    unawaited(Future<DeviceOutputSubmissionResult>.sync(() => executor.grant.output.submit(frame)).then<void>(
      (result) => dispatch(() {
        if (!identical(_inFlight, branch)) return;
        if (_submitDeadlineMs != null && nowMs() >= _submitDeadlineMs!) {
          _submitTimedOut(branch);
          return;
        }
        _submitTimer?.cancel();
        _submitDeadlineMs = null;
        _inFlight = null;
        if (_disposed || !executor.isUsable) return;
        if (!isCurrent(branch.binding)) {
          if (result.isAccepted && executor.pendingIdle != null) {
            _activeEndMs = null;
            _activeBinding = null;
            _drain();
          } else {
            _candidate = null;
            _stopTimer?.cancel();
            executor.invalidate();
          }
          return;
        }
        if (result.isAccepted) {
          _activeEndMs = (branch.command as DeviceExecutorFrame).endAtMs;
          _activeBinding = branch.binding;
        } else {
          // Close the route before notifying observers, which may re-enter.
          _isolate();
          if (result.status == DeviceOutputSubmissionStatus.safetyStopFailed) {
            cleanupTracker.recordSafetyFailure(executor.grant.target);
          }
        }
        try {
          onResult(branch, result);
        } catch (error, stack) {
          _isolate();
          onFailure(error, stack);
          return;
        }
        if (!result.isAccepted) {
          return;
        }
        _drain();
      }),
      onError: (Object error, StackTrace stack) => dispatch(() {
        if (!identical(_inFlight, branch)) return;
        _isolate();
        if (!_disposed) onFailure(error, stack);
      }),
    ));
  }

  void _submitTimedOut(DeviceOutputBranch branch) {
    if (_disposed || !executor.isUsable || !identical(_inFlight, branch)) return;
    final deadline = _submitDeadlineMs;
    if (deadline == null) return;
    final remaining = deadline - nowMs();
    if (remaining > 0) {
      _submitTimer = scheduleTimer(Duration(milliseconds: remaining), () => dispatch(() => _submitTimedOut(branch)));
      return;
    }
    _isolate();
    onFailure(TimeoutException('Device submit did not complete within observation budget'), StackTrace.current);
  }

  /// Does not wait for the original API Future before starting exact cleanup.
  void _isolate() {
    if (_isolated) return;
    _isolated = true;
    _candidate = null;
    _inFlight = null;
    _idleInFlight = null;
    _timer?.cancel();
    _stopTimer?.cancel();
    _submitTimer?.cancel();
    _submitDeadlineMs = null;
    executor.invalidate();
    cleanupTracker.release(executor.grant);
  }

  void _registerStopBudget(DeviceExecutorIdle idle) {
    final start = executor.earliestIdleAtMs ?? idle.receivedAtMs;
    final deadline = start + stopTimeout.inMilliseconds;
    if (_stopDeadlineMs == null || deadline < _stopDeadlineMs!) {
      _stopDeadlineMs = deadline;
      _stopTimer?.cancel();
      final remaining = deadline - nowMs();
      _stopTimer = scheduleTimer(Duration(milliseconds: remaining > 0 ? remaining : 0), () => dispatch(_stopTimedOut));
    }
  }

  void _stopTimedOut() {
    if (_disposed || !executor.isUsable || executor.pendingIdle == null) return;
    final deadline = _stopDeadlineMs;
    if (deadline == null) return;
    final remaining = deadline - nowMs();
    if (remaining > 0) {
      _stopTimer = scheduleTimer(Duration(milliseconds: remaining), () => dispatch(_stopTimedOut));
      return;
    }
    _isolate();
    onFailure(TimeoutException('Device idle did not complete within stop budget'), StackTrace.current);
  }

  void _submitIdle(DeviceExecutorIdle idle) {
    if (_idleInFlight != null || _inFlight != null || !executor.isUsable) return;
    _idleInFlight = idle;
    try {
      onIdleRequired(idle);
    } catch (error, stack) {
      _isolate();
      onFailure(error, stack);
      return;
    }
    if (_disposed || !executor.isUsable || !identical(_idleInFlight, idle)) return;
    unawaited(Future<DeviceOutputSubmissionResult>.sync(executor.grant.output.submitIdle).then<void>(
      (result) => dispatch(() {
        if (!identical(_idleInFlight, idle)) return;
        _idleInFlight = null;
        if (_disposed || !executor.isUsable) return;
        if (_stopDeadlineMs != null && nowMs() >= _stopDeadlineMs!) {
          _stopTimedOut();
          return;
        }
        if (!result.isAccepted) {
          _isolate();
          if (result.status == DeviceOutputSubmissionStatus.safetyStopFailed) {
            cleanupTracker.recordSafetyFailure(executor.grant.target);
          }
          try {
            onIdleResult?.call(idle, result);
          } catch (error, stack) {
            onFailure(error, stack);
            return;
          }
          onFailure(StateError('Device idle rejected: ${result.status.name}'), StackTrace.current);
          return;
        }
        // Repeated idle requests while this call was in flight are covered by
        // this one stop: no new submit can enter the occupied serial slot.
        executor.completeIdle();
        _activeEndMs = null;
        _activeBinding = null;
        _stopDeadlineMs = null;
        _stopTimer?.cancel();
        _stopTimer = null;
        try {
          onIdleResult?.call(idle, result);
        } catch (error, stack) {
          _isolate();
          onFailure(error, stack);
          return;
        }
        _drain();
      }),
      onError: (Object error, StackTrace stack) => dispatch(() {
        if (!identical(_idleInFlight, idle)) return;
        if (_disposed || !executor.isUsable) return;
        _isolate();
        onFailure(error, stack);
      }),
    ));
  }

  void _scheduleNext(int now) {
    int? deadline = _activeEndMs;
    final candidate = _candidate?.command;
    if (candidate is DeviceExecutorFrame && candidate.startAtMs > now &&
        (deadline == null || candidate.startAtMs < deadline)) {
      deadline = candidate.startAtMs;
    }
    if (deadline == null) return;
    final remaining = deadline - now;
    _timer = scheduleTimer(Duration(milliseconds: remaining > 0 ? remaining : 0), () => dispatch(_drain));
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _stopTimer?.cancel();
    _submitTimer?.cancel();
    _candidate = null;
    executor.invalidate();
  }
}
