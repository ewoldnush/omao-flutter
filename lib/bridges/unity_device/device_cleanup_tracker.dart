import 'dart:async';
import 'dart:collection';

import '../../core/logging/app_logger.dart';
import '../../features/device/application/control/device_control_actions.dart';
import '../../features/device/application/control/device_control_target.dart';
import 'device_grant_ledger.dart';

enum DeviceCleanupCallStatus { pending, completed, failed }

void _directCleanupDispatch(void Function() callback) => callback();

/// Observations of one original cancel call. Unknown does not cancel its Future.
final class DeviceCancelObservation {
  DeviceCancelObservation._(this.target, this.deadlineMs);
  final DeviceSignalControlTarget target;
  final int deadlineMs;
  DeviceCleanupCallStatus callStatus = DeviceCleanupCallStatus.pending;
  DeviceOutputCancelResult? result;
  bool resultSettled = false;
  bool unknown = false;
  Timer? _timer;
}

/// Release completion and old-binding termination are independent facts.
final class DeviceReleaseObservation {
  DeviceReleaseObservation._(this.grant, this.deadlineMs, this.baselineRevision);
  final DeviceOutputGrant grant;
  final int deadlineMs;
  int? baselineRevision;
  DeviceCleanupCallStatus callStatus = DeviceCleanupCallStatus.pending;
  DeviceOutputControlState? latestState;
  bool bindingEnded = false;
  bool safetyStopFailed = false;
  bool unknown = false;
  Timer? _timer;
  StreamSubscription<DeviceOutputControlState>? _subscription;
}

/// App-lifetime owner for original cleanup calls and exact-session isolation.
/// Callbacks must enter the Bridge reducer before changing any output state.
final class DeviceCleanupTracker {
  DeviceCleanupTracker({required this.actions, required this.nowMs,
      required this.onChanged, this.timeout = const Duration(seconds: 2),
      this.recoveryTimeout = const Duration(seconds: 2),
      this.dispatch = _directCleanupDispatch});

  final DeviceControlActions actions;
  final int Function() nowMs;
  final void Function() onChanged;
  final Duration timeout;
  final Duration recoveryTimeout;
  final void Function(void Function()) dispatch;
  final Map<DeviceOutputRequest, DeviceCancelObservation> _cancels = HashMap.identity();
  final Map<DeviceOutputGrantId, DeviceReleaseObservation> _releases = HashMap.identity();
  final Set<DeviceSignalControlTarget> _unsafeSessions = {};
  bool _disposed = false;
  DeviceGrantLedger? _grantLedger;

  /// One ledger per app-lifetime cleanup owner, shared by all preparations.
  DeviceGrantLedger get grantLedger => _grantLedger ??= DeviceGrantLedger(
    actions: actions, nowMs: nowMs, onChanged: _notify, dispatch: dispatch,
    releaseTimeout: timeout,
    recoveryTimeout: recoveryTimeout,
  );

  DeviceCancelObservation cancel(DeviceOutputRequest request, DeviceSignalControlTarget target,
      {void Function(DeviceOutputGrant grant)? onLateGrant}) {
    if (_disposed) throw StateError('Cleanup tracker is disposed');
    final existing = _cancels[request];
    if (existing != null) {
      if (existing.target != target) throw StateError('Request target mismatch');
      return existing;
    }
    final record = DeviceCancelObservation._(target, nowMs() + timeout.inMilliseconds);
    _cancels[request] = record;
    record._timer = Timer(timeout, () => dispatch(() => _cancelDeadline(record)));
    // Keep observing the original result even if cancellation times out or
    // reports alreadyCompleted. A supplied handler owns late-grant cleanup.
    unawaited(Future<DeviceOutputGrantResult>.sync(() => request.result).then((result) => dispatch(() {
      try {
        if (result is DeviceOutputGranted && result.grant.owner == DeviceOutputOwner.story &&
            result.grant.target == target) {
          if (onLateGrant != null) {
            onLateGrant(result.grant);
          } else {
            release(result.grant);
          }
        }
      } catch (error, stack) {
        AppLogger().error('[UnityDevice] late grant cleanup failed', error: error, stackTrace: stack);
      } finally {
        requestResultSettled(request);
      }
    }), onError: (Object error, StackTrace stack) => dispatch(() {
      requestResultSettled(request);
    })));
    unawaited(Future<DeviceOutputCancelResult>.sync(request.cancel).then((result) => dispatch(() {
      if (nowMs() >= record.deadlineMs) _cancelDeadline(record);
      record.callStatus = DeviceCleanupCallStatus.completed;
      record.result = result;
      record._timer?.cancel();
      _notify();
    }), onError: (Object error, StackTrace stack) => dispatch(() {
      if (nowMs() >= record.deadlineMs) _cancelDeadline(record);
      record.callStatus = DeviceCleanupCallStatus.failed;
      record.unknown = true;
      record._timer?.cancel();
      _notify();
    })));
    return record;
  }

  /// Called when the original request.result has actually completed.
  void requestResultSettled(DeviceOutputRequest request) {
    final record = _cancels[request];
    if (record == null || record.resultSettled) return;
    record.resultSettled = true;
    _notify();
  }

  DeviceReleaseObservation release(DeviceOutputGrant grant, {int? baselineRevision}) {
    final existing = _releases[grant.id];
    if (existing != null) {
      if (existing.grant.target != grant.target || existing.grant.owner != grant.owner) {
        throw StateError('Grant identity mismatch');
      }
      return existing;
    }
    if (grant.owner != DeviceOutputOwner.story || (baselineRevision != null && baselineRevision < 0)) {
      throw ArgumentError('Invalid story grant or baseline revision');
    }
    final record = DeviceReleaseObservation._(grant, nowMs() + timeout.inMilliseconds, baselineRevision);
    _releases[grant.id] = record;
    if (_disposed) {
      // Still release a late grant after app-container disposal, without
      // creating new timers or subscriptions owned by the disposed container.
      record.unknown = true;
      unawaited(Future<void>.sync(() => actions.releaseOutput(grant)).then((_) {
        record.callStatus = DeviceCleanupCallStatus.completed;
      }, onError: (Object error, StackTrace stack) {
        record.callStatus = DeviceCleanupCallStatus.failed;
      }));
      return record;
    }
    // Attach before release; state is always checked against the exact target.
    try {
      final subscription = actions.watchOutputState(
        logicalDeviceId: grant.target.logicalDeviceId,
        connectionSessionId: grant.target.connectionSessionId,
      ).listen((state) => dispatch(() => _observe(record, state)), onError: (Object error, StackTrace stack) => dispatch(() {
        record.unknown = true;
        _notify();
      }), onDone: () => dispatch(() {
        if (!record.bindingEnded) {
          record.unknown = true;
          _notify();
        }
      }));
      record._subscription = subscription;
    } catch (_) {
      record.unknown = true;
    }
    record._timer = Timer(timeout, () => dispatch(() => _releaseDeadline(record)));
    unawaited(Future<void>.sync(() => actions.releaseOutput(grant)).then((_) => dispatch(() {
      if (nowMs() >= record.deadlineMs) _releaseDeadline(record);
      record.callStatus = DeviceCleanupCallStatus.completed;
      _finishObservationIfSettled(record);
      _notify();
    }), onError: (Object error, StackTrace stack) => dispatch(() {
      if (nowMs() >= record.deadlineMs) _releaseDeadline(record);
      record.callStatus = DeviceCleanupCallStatus.failed;
      record.unknown = true;
      _notify();
    })));
    return record;
  }

  void _observe(DeviceReleaseObservation record, DeviceOutputControlState state) {
    if (state.target != record.grant.target ||
        (record.latestState != null && state.revision <= record.latestState!.revision)) return;
    if (record.baselineRevision != null && state.revision <= record.baselineRevision!) return;
    if (nowMs() >= record.deadlineMs) _releaseDeadline(record);
    if (state.status == DeviceOutputControlStatus.revoked &&
        state.revocationReason == DeviceOutputRevocationReason.safetyStopFailed) {
      record.safetyStopFailed = true;
      _unsafeSessions.add(state.target);
    }
    if (record.baselineRevision == null) {
      record.baselineRevision = state.revision;
      record.latestState = state;
      _notify();
      return;
    }
    record.latestState = state;
    if (!state.isActive(record.grant)) record.bindingEnded = true;
    _finishObservationIfSettled(record);
    _notify();
  }

  /// Explicit exact-session loss proves the old binding ended, not stop success.
  void sessionEnded(DeviceSignalControlTarget target) {
    for (final record in _releases.values) {
      if (record.grant.target == target) {
        record.bindingEnded = true;
        _finishObservationIfSettled(record);
      }
    }
    _notify();
  }

  bool isIsolated(DeviceSignalControlTarget target) {
    final cancelPending = _cancels.values.any((record) => record.target == target &&
        (record.callStatus != DeviceCleanupCallStatus.completed || !record.resultSettled));
    final releasePending = _releases.values.any((record) => record.grant.target == target &&
        (record.callStatus != DeviceCleanupCallStatus.completed || !record.bindingEnded || record.safetyStopFailed));
    return _unsafeSessions.contains(target) || cancelPending || releasePending;
  }

  /// A typed Device safety failure remains attached to its exact session.
  void recordSafetyFailure(DeviceSignalControlTarget target) {
    if (_unsafeSessions.add(target)) _notify();
  }

  void _cancelDeadline(DeviceCancelObservation record) {
    if (record.callStatus != DeviceCleanupCallStatus.pending) return;
    final remaining = record.deadlineMs - nowMs();
    if (remaining > 0) {
      record._timer = Timer(Duration(milliseconds: remaining), () => dispatch(() => _cancelDeadline(record)));
      return;
    }
    record.unknown = true;
    _notify();
  }

  void _releaseDeadline(DeviceReleaseObservation record) {
    if (record.callStatus == DeviceCleanupCallStatus.completed && record.bindingEnded) return;
    final remaining = record.deadlineMs - nowMs();
    if (remaining > 0) {
      record._timer = Timer(Duration(milliseconds: remaining), () => dispatch(() => _releaseDeadline(record)));
      return;
    }
    record.unknown = true;
    _notify();
  }

  void _finishObservationIfSettled(DeviceReleaseObservation record) {
    if (record.callStatus != DeviceCleanupCallStatus.completed || !record.bindingEnded) return;
    record._timer?.cancel();
    final subscription = record._subscription;
    record._subscription = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

  void _notify() {
    if (_disposed) return;
    try { onChanged(); } catch (error, stack) {
      AppLogger().error('[UnityDevice] cleanup observer failed', error: error, stackTrace: stack);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _grantLedger?.dispose();
    for (final record in _cancels.values) { record._timer?.cancel(); }
    for (final record in _releases.values) {
      record._timer?.cancel();
      final subscription = record._subscription;
      record._subscription = null;
      if (subscription != null) unawaited(subscription.cancel());
    }
  }
}
