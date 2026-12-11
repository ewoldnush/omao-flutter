import 'dart:async';

import '../../core/logging/app_logger.dart';
import '../../features/device/application/control/device_control_actions.dart';
import '../../features/device/application/control/device_control_target.dart';
import '../../features/device/application/control/device_target_provider.dart';
import 'compat/device_session_capability_adapter.dart';
import 'device_cleanup_tracker.dart';
import 'device_grant_ledger.dart';
import 'story_unity_device_bridge.dart';

/// Identity of one attempt, scoped to a visit and an exact physical session.
final class DevicePreparationIdentity {
  const DevicePreparationIdentity({
    required this.visit,
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.sequence,
    required this.deadlineMs,
  });

  final UnityDeviceVisit visit;
  final String logicalDeviceId;
  final int connectionSessionId;
  final int sequence;
  final int deadlineMs;
}

sealed class DevicePreparationEvent {
  const DevicePreparationEvent(this.identity);
  final DevicePreparationIdentity identity;
}

final class DevicePreparationResult extends DevicePreparationEvent {
  const DevicePreparationResult(super.identity, this.result);
  final DeviceOutputGrantResult result;
}

final class DevicePreparationTimeout extends DevicePreparationEvent {
  const DevicePreparationTimeout(super.identity);
}

final class DevicePreparationCancelled extends DevicePreparationEvent {
  const DevicePreparationCancelled(super.identity);
}

final class DevicePreparationFailure extends DevicePreparationEvent {
  const DevicePreparationFailure(super.identity, this.error, this.stackTrace);
  final Object error;
  final StackTrace stackTrace;
}

typedef _PreparationKey = ({int account, int visit, String device, int session});

/// Starts one Device request per visit/session; confirmation remains C5.
///
/// All public methods and [onEvent] run synchronously on the Dart isolate.
/// The event receiver must route events through the Bridge reducer before it
/// changes readiness or output state.
final class DevicePreparationCoordinator {
  DevicePreparationCoordinator({
    required this.actions,
    required this.nowMs,
    required this.onEvent,
    required this.cleanupTracker,
    this.timeout = const Duration(seconds: 10),
    void Function(void Function())? dispatch,
  }) : dispatch = dispatch ?? cleanupTracker.dispatch {
    if (!identical(actions, cleanupTracker.actions)) {
      throw ArgumentError('Preparation and cleanup must use the same Device actions');
    }
  }

  final DeviceControlActions actions;
  final int Function() nowMs;
  final void Function(DevicePreparationEvent event) onEvent;
  final DeviceCleanupTracker cleanupTracker;
  DeviceGrantLedger get grantLedger => cleanupTracker.grantLedger;
  final Duration timeout;
  final void Function(void Function()) dispatch;
  final Map<_PreparationKey, _Preparation> _operations = {};
  int _sequence = 0;

  DevicePreparationIdentity register({
    required UnityDeviceVisit visit,
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    if (visit.sessionGeneration <= 0 || visit.token <= 0 ||
        logicalDeviceId.trim().isEmpty || connectionSessionId <= 0 ||
        timeout.inMilliseconds <= 0) {
      throw ArgumentError('Invalid preparation identity or timeout');
    }
    final key = (account: visit.sessionGeneration, visit: visit.token,
        device: logicalDeviceId, session: connectionSessionId);
    final existing = _operations[key];
    if (existing != null) return existing.identity;
    final identity = DevicePreparationIdentity(
      visit: visit,
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
      sequence: ++_sequence,
      deadlineMs: nowMs() + timeout.inMilliseconds,
    );
    final operation = _Preparation(identity);
    _operations[key] = operation;
    operation.timer = Timer(timeout, () => dispatch(() => _onTimer(operation)));
    return identity;
  }

  /// Starts only after same-session capability and target are both available.
  /// outputStopping and missing facts wait under the original deadline.
  void observeFacts({
    required DevicePreparationIdentity identity,
    required UnityDeviceCapabilitySnapshot? capability,
    required DeviceTargetAvailability target,
  }) {
    final operation = _find(identity);
    if (operation == null || operation.terminal || _expireIfDue(operation) ||
        operation.request != null || operation.resultReceived) return;
    if (capability == null ||
        capability.logicalDeviceId != identity.logicalDeviceId ||
        capability.connectionSessionId != identity.connectionSessionId ||
        target is! DeviceTargetAvailable ||
        target.target.logicalDeviceId != identity.logicalDeviceId ||
        target.target.connectionSessionId != identity.connectionSessionId) return;
    if (cleanupTracker.isIsolated(target.target) || grantLedger.isIsolated(target.target)) return;
    final hasOtherPreparation = _operations.values.any((other) =>
        !identical(other, operation) && (!other.terminal || other.terminating) && other.request != null &&
        other.identity.logicalDeviceId == identity.logicalDeviceId &&
        other.identity.connectionSessionId == identity.connectionSessionId);
    if (hasOtherPreparation) return;
    try {
      final request = actions.requestOutput(
        logicalDeviceId: identity.logicalDeviceId,
        connectionSessionId: identity.connectionSessionId,
        owner: DeviceOutputOwner.story,
        requestId: 'unity-device-${identity.sequence}',
      );
      operation.request = request;
      unawaited(request.result.then(
        (result) => dispatch(() => _result(operation, result)),
        onError: (Object error, StackTrace stack) => dispatch(() => _failure(operation, error, stack)),
      ));
    } catch (error, stack) {
      _failure(operation, error, stack);
    }
  }

  /// C5 calls this only after grant state and executor have been confirmed.
  bool confirm(DevicePreparationIdentity identity) {
    final operation = _find(identity);
    if (operation == null || operation.terminal || _expireIfDue(operation) ||
        !operation.resultReceived || !operation.granted) return false;
    operation.terminal = true;
    operation.confirmed = true;
    operation.timer?.cancel();
    return true;
  }

  bool isConfirmed(DevicePreparationIdentity identity) =>
      _find(identity)?.confirmed ?? false;

  bool isPending(DevicePreparationIdentity identity) {
    final operation = _find(identity);
    return operation != null && !operation.terminal && nowMs() < identity.deadlineMs;
  }

  bool isConfirmedGrant(DevicePreparationIdentity identity, DeviceOutputGrant grant) {
    final operation = _find(identity);
    return operation != null && operation.confirmed &&
        identical(operation.grant?.id, grant.id) && operation.grant?.target == grant.target;
  }

  /// Before confirmation, only the grant returned to this exact operation
  /// may start the atomic state observation.
  bool isPendingGrant(DevicePreparationIdentity identity, DeviceOutputGrant grant) {
    final operation = _find(identity);
    return operation != null && !operation.terminal && nowMs() < identity.deadlineMs &&
        operation.resultReceived && operation.granted &&
        identical(operation.grant?.id, grant.id) && operation.grant?.target == grant.target;
  }

  /// Invalidates one preparation before initiating cancellation / release.
  /// Already confirmed grants belong to the ready-output cleanup path.
  bool cancel(DevicePreparationIdentity identity) {
    final operation = _find(identity);
    if (operation == null || operation.terminal) return false;
    operation.terminal = true;
    operation.timer?.cancel();
    operation.terminating = true;
    try {
      // Remove eligibility before Device cancellation can emit state changes.
      _emit(DevicePreparationCancelled(identity));
      _cancelRequest(operation);
      final grant = operation.grant;
      if (grant != null) _releaseGrant(operation, grant);
    } finally {
      operation.terminating = false;
    }
    return true;
  }

  /// Cancels preparations belonging only to the supplied account and visit.
  void cancelVisit(UnityDeviceVisit visit) {
    grantLedger.endVisit(visit);
    final operations = _operations.values.toList(growable: false);
    for (final operation in operations) {
      final owner = operation.identity.visit;
      if (owner.sessionGeneration == visit.sessionGeneration && owner.token == visit.token) {
        cancel(operation.identity);
      }
    }
  }

  _Preparation? _find(DevicePreparationIdentity identity) {
    final key = (account: identity.visit.sessionGeneration, visit: identity.visit.token,
        device: identity.logicalDeviceId, session: identity.connectionSessionId);
    final operation = _operations[key];
    return identical(operation?.identity, identity) ? operation : null;
  }

  bool _expireIfDue(_Preparation operation) {
    if (operation.terminal || nowMs() < operation.identity.deadlineMs) return false;
    operation.terminal = true;
    operation.timer?.cancel();
    operation.terminating = true;
    try {
      // The timeout event clears the pending route before cleanup side effects.
      _emit(DevicePreparationTimeout(operation.identity));
      _cancelRequest(operation);
      final grant = operation.grant;
      if (grant != null) _releaseGrant(operation, grant);
    } finally {
      operation.terminating = false;
    }
    return true;
  }

  void _onTimer(_Preparation operation) {
    if (operation.terminal || _expireIfDue(operation)) return;
    final remainingMs = operation.identity.deadlineMs - nowMs();
    operation.timer = Timer(Duration(milliseconds: remainingMs), () => dispatch(() => _onTimer(operation)));
  }

  void _result(_Preparation operation, DeviceOutputGrantResult result) {
    if (result is DeviceOutputGranted &&
        (result.grant.owner != DeviceOutputOwner.story ||
            result.grant.target.logicalDeviceId != operation.identity.logicalDeviceId ||
            result.grant.target.connectionSessionId != operation.identity.connectionSessionId)) {
      _failure(operation, StateError('Grant does not match preparation identity'), StackTrace.current);
      return;
    }
    if (result is DeviceOutputGranted) {
      grantLedger.register(operation.identity.visit, result.grant);
    }
    final expired = _expireIfDue(operation);
    if (operation.terminal || expired) {
      if (result is DeviceOutputGranted) _releaseGrant(operation, result.grant);
      final request = operation.request;
      if (request != null) cleanupTracker.requestResultSettled(request);
      return;
    }
    operation.resultReceived = true;
    operation.granted = result is DeviceOutputGranted;
    if (result is DeviceOutputGranted) operation.grant = result.grant;
    if (!operation.granted) {
      operation.terminal = true;
      operation.timer?.cancel();
    }
    if (!_emit(DevicePreparationResult(operation.identity, result)) &&
        result is DeviceOutputGranted) {
      operation.terminal = true;
      operation.timer?.cancel();
      operation.grant = null;
      _releaseGrant(operation, result.grant);
    }
  }

  void _failure(_Preparation operation, Object error, StackTrace stack) {
    if (operation.terminal || _expireIfDue(operation)) {
      final request = operation.request;
      if (request != null) cleanupTracker.requestResultSettled(request);
      return;
    }
    operation.terminal = true;
    operation.timer?.cancel();
    _emit(DevicePreparationFailure(operation.identity, error, stack));
  }

  bool _emit(DevicePreparationEvent event) {
    try {
      onEvent(event);
      return true;
    } catch (error, stack) {
      _logFailure(error, stack);
      return false;
    }
  }

  void _cancelRequest(_Preparation operation) {
    final request = operation.request;
    if (request == null || operation.resultReceived || operation.cancelStarted) return;
    operation.cancelStarted = true;
    cleanupTracker.cancel(request, DeviceSignalControlTarget(
      logicalDeviceId: operation.identity.logicalDeviceId,
      connectionSessionId: operation.identity.connectionSessionId,
    ), onLateGrant: (grant) => _releaseGrant(operation, grant));
  }

  void _releaseGrant(_Preparation operation, DeviceOutputGrant grant) {
    if (grant.owner != DeviceOutputOwner.story ||
        grant.target.logicalDeviceId != operation.identity.logicalDeviceId ||
        grant.target.connectionSessionId != operation.identity.connectionSessionId ||
        !operation.releasedGrantIds.add(grant.id)) return;
    grantLedger.register(operation.identity.visit, grant);
    grantLedger.endRoute(grant);
  }

  static void _logFailure(Object error, StackTrace stack) {
    AppLogger().error('[UnityDevice] preparation cleanup failed', error: error, stackTrace: stack);
  }
}

final class _Preparation {
  _Preparation(this.identity);
  final DevicePreparationIdentity identity;
  Timer? timer;
  DeviceOutputRequest? request;
  bool resultReceived = false;
  bool granted = false;
  DeviceOutputGrant? grant;
  bool cancelStarted = false;
  final Set<DeviceOutputGrantId> releasedGrantIds = {};
  bool terminal = false;
  bool terminating = false;
  bool confirmed = false;
}
