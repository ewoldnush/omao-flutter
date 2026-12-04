import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import '../../../../core/bluetooth/ble_output_stop_registry.dart';
import '../../../../core/logging/app_logger.dart';
import 'device_control_actions.dart';
import 'device_logical_output_adapter.dart';
import 'device_output_arbitration_policy.dart';
import 'device_control_target.dart';
import 'device_output_contract.dart';

enum DeviceOutputStopReason {
  idleRequested,
  released,
  ownerPreempted,
  disconnectRequested,
  sessionInvalidated,
  productConflict,
  outputWriteFailed,
}

/// Internal exact-session key. It deliberately does not expose a control
/// target or grant to callers that only need to manage a fence.
final class DeviceExactSessionKey {
  const DeviceExactSessionKey({
    required this.logicalDeviceId,
    required this.connectionSessionId,
  });

  final String logicalDeviceId;
  final int connectionSessionId;

  String get value => '$logicalDeviceId#$connectionSessionId';
}

sealed class DeviceOutputDomainAvailability {
  const DeviceOutputDomainAvailability();
}

final class DeviceOutputDomainReady extends DeviceOutputDomainAvailability {
  const DeviceOutputDomainReady();
}

final class DeviceOutputDomainUnavailable
    extends DeviceOutputDomainAvailability {
  const DeviceOutputDomainUnavailable(this.reason);
  final DeviceOutputDomainUnavailableReason reason;
}

enum DeviceOutputDomainUnavailableReason {
  slotMissing,
  stopPending,
  safetyStopFailed,
  outputInvalidated,
}

sealed class DeviceOutputStopResult {
  const DeviceOutputStopResult();
}

class DeviceOutputStopSucceeded extends DeviceOutputStopResult {
  const DeviceOutputStopSucceeded();
}

class DeviceOutputStopAdapterFailed extends DeviceOutputStopResult {
  const DeviceOutputStopAdapterFailed();
}

class DeviceOutputStopTargetUnavailable extends DeviceOutputStopResult {
  const DeviceOutputStopTargetUnavailable();
}

sealed class DeviceOutputStopOutcome {
  const DeviceOutputStopOutcome();
}

final class DeviceOutputStopped extends DeviceOutputStopOutcome {
  const DeviceOutputStopped();
}

final class DeviceOutputAlreadyInactive extends DeviceOutputStopOutcome {
  const DeviceOutputAlreadyInactive();
}

final class DeviceOutputTargetUnavailable extends DeviceOutputStopOutcome {
  const DeviceOutputTargetUnavailable();
}

final class DeviceOutputSafetyStopFailed extends DeviceOutputStopOutcome {
  const DeviceOutputSafetyStopFailed();
}

/// Injectable timer boundary for output delay and duration scheduling.
///
/// Manager owns logical timing; adapters always receive a frame with protocol
/// delay/duration cleared. Tests can replace this with a deterministic clock.
abstract interface class DeviceOutputClock {
  Duration get now;

  Timer schedule(Duration delay, void Function() callback);
}

class SystemDeviceOutputClock implements DeviceOutputClock {
  SystemDeviceOutputClock() : _stopwatch = Stopwatch()..start();

  final Stopwatch _stopwatch;

  @override
  Duration get now => _stopwatch.elapsed;

  @override
  Timer schedule(Duration delay, void Function() callback) =>
      Timer(delay, callback);
}

/// Owns output authorization, state and safe stop for exact target sessions.
class DeviceControlManager {
  DeviceControlManager({
    required DeviceLogicalOutputAdapterFactory adapterFactory,
    DeviceOutputArbitrationPolicy arbitrationPolicy =
        const DeviceOutputArbitrationPolicy(),
    DeviceOutputClock? clock,
    BleOutputStopRegistry? outputStopRegistry,
  }) : _adapterFactory = adapterFactory,
       _arbitrationPolicy = arbitrationPolicy,
       _clock = clock ?? SystemDeviceOutputClock(),
       _outputStopRegistry = outputStopRegistry ?? BleOutputStopRegistry();

  final DeviceLogicalOutputAdapterFactory _adapterFactory;
  final DeviceOutputArbitrationPolicy _arbitrationPolicy;
  final DeviceOutputClock _clock;
  final BleOutputStopRegistry _outputStopRegistry;
  final Map<String, _TargetControlSlot> _slots = {};
  final Map<String, StreamController<DeviceOutputControlState>> _states = {};
  final Map<String, StreamController<DeviceOutputDomainAvailability>> _domains =
      {};
  final Map<String, StreamSubscription<BleOutputStopSessionStatus>>
  _stopStatusSubscriptions = {};
  final Set<String> _invalidatedSessions = <String>{};
  final _ControlWatchSerialExecutor _watchSerial =
      _ControlWatchSerialExecutor();
  final Map<String, DeviceOutputControlState> _lastPublishedStates = {};
  final Map<String, DeviceOutputDomainAvailability> _lastPublishedDomains = {};
  final Map<String, _ManagedOutputRequest> _requests = {};
  final Set<String> _requestPumps = <String>{};
  var _nextRequestSequence = 0;
  var _disposed = false;

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final slots = _slots.values.toList(growable: false);
    for (final slot in slots) {
      slot.gateOpen = false;
      _invalidate(slot);
      // [_stop] registers the Registry operation before its first await. Do
      // not await it here: manager disposal must not abandon the ticket when
      // an adapter is hung, and the Registry owns its timeout/completion.
      unawaited(_stop(slot, DeviceOutputStopReason.sessionInvalidated));
    }
    await Future.wait(
      _stopStatusSubscriptions.values.map(
        (subscription) => subscription.cancel(),
      ),
    );
    _stopStatusSubscriptions.clear();
    await Future.wait(_states.values.map((controller) => controller.close()));
    await Future.wait(_domains.values.map((controller) => controller.close()));
    _watchSerial.close();
    _states.clear();
    _domains.clear();
    _lastPublishedStates.clear();
    _lastPublishedDomains.clear();
    for (final request in _requests.values) {
      request._complete(const DeviceOutputCancelled());
    }
    _requests.clear();
    _slots.clear();
  }

  /// Creates (or returns) the one cancellable request identified by owner,
  /// exact target and feature-owned request id. This intentionally wraps the
  /// existing arbitration path: a request never owns a BLE output by itself.
  DeviceOutputRequest requestOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
    required String requestId,
  }) {
    final key = '${target.key}|${owner.name}|$requestId';
    final existing = _requests[key];
    if (existing != null) return existing;
    final request = _ManagedOutputRequest(
      target: target,
      owner: owner,
      generation: _nextRequestSequence++,
      onCancel: () => _cancelRequest(key),
    );
    // A source owns at most one still-pending intent for an exact target.
    // A later intent replaces it before Device selects the next owner.
    final replaced = _requests.entries
        .where(
          (entry) =>
              entry.value.target == target &&
              entry.value.owner == owner &&
              !entry.value._completed,
        )
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final replacedKey in replaced) {
      _supersedeRequest(replacedKey);
    }
    _requests[key] = request;
    _supersedeLosingRequests(target.key);
    _scheduleRequestPump(target.key);
    return request;
  }

  Future<DeviceOutputCancelResult> _cancelRequest(String key) async {
    final request = _requests[key];
    if (request == null) return DeviceOutputCancelResult.alreadyCompleted;
    if (request._cancelled) return DeviceOutputCancelResult.alreadyCancelled;
    if (request._completed) return DeviceOutputCancelResult.alreadyCompleted;
    request._cancelled = true;
    request._cancelSignal.complete();
    request._complete(const DeviceOutputCancelled());
    _requests.remove(key);
    _scheduleRequestPump(request.target.key);
    return DeviceOutputCancelResult.cancelled;
  }

  void _scheduleRequestPump(String targetKey) {
    if (!_requestPumps.add(targetKey)) return;
    unawaited(
      Future<void>.microtask(() async {
        try {
          while (!_disposed) {
            final candidate = _nextPendingRequest(targetKey);
            if (candidate == null) return;
            _supersedeLosingRequests(targetKey, winner: candidate);
            candidate.request._driving = true;
            await _driveRequest(
              candidate.key,
              candidate.request,
              candidate.request.target,
              candidate.request.owner,
            );
            candidate.request._driving = false;
          }
        } finally {
          _requestPumps.remove(targetKey);
          if (!_disposed && _nextPendingRequest(targetKey) != null) {
            _scheduleRequestPump(targetKey);
          }
        }
      }),
    );
  }

  _PendingOutputRequest? _nextPendingRequest(String targetKey) {
    final candidates = <_PendingOutputRequest>[];
    for (final entry in _requests.entries) {
      final request = entry.value;
      if (request.target.key != targetKey ||
          request._cancelled ||
          request._completed ||
          request._driving) {
        continue;
      }
      candidates.add(_PendingOutputRequest(entry.key, request));
    }
    if (candidates.isEmpty) return null;
    candidates.sort((left, right) {
      final priority = _ownerPriority(
        right.request.owner,
      ).compareTo(_ownerPriority(left.request.owner));
      if (priority != 0) return priority;
      return right.request.generation.compareTo(left.request.generation);
    });
    return candidates.first;
  }

  void _supersedeLosingRequests(
    String targetKey, {
    _PendingOutputRequest? winner,
  }) {
    final effectiveWinner = winner ?? _currentRequestWinner(targetKey);
    if (effectiveWinner == null) return;
    final winnerPriority = _ownerPriority(effectiveWinner.request.owner);
    final superseded = _requests.entries
        .where((entry) {
          final request = entry.value;
          if (entry.key == effectiveWinner.key ||
              request.target.key != targetKey ||
              request._cancelled ||
              request._completed) {
            return false;
          }
          final priority = _ownerPriority(request.owner);
          return winnerPriority > priority ||
              (winnerPriority == priority &&
                  effectiveWinner.request.generation > request.generation);
        })
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final key in superseded) {
      _supersedeRequest(key);
    }
  }

  void _supersedeRequest(String key) {
    final request = _requests.remove(key);
    if (request == null || request._completed) return;
    request._superseded = true;
    if (!request._cancelSignal.isCompleted) request._cancelSignal.complete();
    request._complete(
      const DeviceOutputRejected(DeviceOutputRejectionReason.policyRejected),
    );
  }

  _PendingOutputRequest? _currentRequestWinner(String targetKey) {
    final candidates = <_PendingOutputRequest>[];
    for (final entry in _requests.entries) {
      final request = entry.value;
      if (request.target.key != targetKey ||
          request._cancelled ||
          request._completed) {
        continue;
      }
      candidates.add(_PendingOutputRequest(entry.key, request));
    }
    if (candidates.isEmpty) return null;
    candidates.sort((left, right) {
      final priority = _ownerPriority(
        right.request.owner,
      ).compareTo(_ownerPriority(left.request.owner));
      if (priority != 0) return priority;
      return right.request.generation.compareTo(left.request.generation);
    });
    return candidates.first;
  }

  bool _isRequestStillEligibleToReceiveGrant(
    String key,
    _ManagedOutputRequest request,
  ) {
    if (_disposed ||
        request._cancelled ||
        request._superseded ||
        request._completed ||
        !identical(_requests[key], request) ||
        _invalidatedSessions.contains(request.target.key) ||
        !_slots.containsKey(request.target.key)) {
      return false;
    }
    final winner = _currentRequestWinner(request.target.key);
    return winner != null &&
        winner.key == key &&
        identical(winner.request, request);
  }

  int _ownerPriority(DeviceOutputOwner owner) =>
      owner == DeviceOutputOwner.story ? 1 : 0;

  Future<void> _driveRequest(
    String key,
    _ManagedOutputRequest request,
    DeviceSignalControlTarget target,
    DeviceOutputOwner owner,
  ) async {
    while (!request._cancelled && !request._superseded && !_disposed) {
      final result = await _acquireOutput(
        target: target,
        owner: owner,
        canIssueGrant:
            () => _isRequestStillEligibleToReceiveGrant(key, request),
      );
      if (request._cancelled || request._superseded || _disposed) {
        if (result case DeviceOutputGranted(:final grant)) {
          await releaseOutput(grant);
        }
        return;
      }
      if (result is! DeviceOutputRejected ||
          result.reason != DeviceOutputRejectionReason.policyRejected ||
          stateOf(target).status != DeviceOutputControlStatus.transitioning) {
        request._complete(result);
        // Keep a successful request for idempotent repeat calls until its
        // grant is released or revoked; rejected requests have no live lease.
        if (result is! DeviceOutputGranted) _requests.remove(key);
        return;
      }

      await Future.any<void>([
        watch(target)
            .firstWhere(
              (state) =>
                  state.status != DeviceOutputControlStatus.transitioning,
            )
            .then<void>((_) {}),
        request._cancelSignal.future,
      ]);
    }
  }

  Future<DeviceOutputGrantResult> _acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
    bool Function()? canIssueGrant,
  }) async {
    if (_invalidatedSessions.contains(target.key)) {
      _logAcquireRejected(target, owner, 'invalidatedSession');
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.targetUnavailable,
      );
    }
    final slot = _slots[target.key];
    if (slot == null) {
      _logAcquireRejected(target, owner, 'slotMissing');
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.outputDomainUnavailable,
      );
    }
    if (!slot.gateOpen) {
      final stopStatus = _outputStopRegistry.statusOf(
        BleDeviceOutputTarget(
          logicalDeviceId: target.logicalDeviceId,
          connectionSessionId: target.connectionSessionId,
        ),
      );
      if (stopStatus == BleOutputStopSessionStatus.pending) {
        _logAcquireRejected(target, owner, 'stopPending');
        return const DeviceOutputRejected(
          DeviceOutputRejectionReason.policyRejected,
        );
      }
      if (stopStatus == BleOutputStopSessionStatus.safetyStopFailed) {
        _logAcquireRejected(target, owner, 'safetyStopFailed');
        return const DeviceOutputRejected(
          DeviceOutputRejectionReason.safetyStopFailed,
        );
      }
      if (slot.productConflict ||
          stopStatus == BleOutputStopSessionStatus.outputInvalidated) {
        _logAcquireRejected(
          target,
          owner,
          'gateClosed productConflict=${slot.productConflict} '
          'stopStatus=${stopStatus.name}',
        );
        return const DeviceOutputRejected(
          DeviceOutputRejectionReason.targetUnavailable,
        );
      }
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.safetyStopFailed,
      );
    }
    if (slot.productConflict) {
      _logAcquireRejected(target, owner, 'productConflict');
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.targetUnavailable,
      );
    }
    if (slot.transitioning) {
      _logAcquireRejected(target, owner, 'transitioning');
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.policyRejected,
      );
    }
    final decision = _arbitrationPolicy.decide(
      DeviceOutputArbitrationInput(
        controlState: slot.state,
        cleanupPending: slot.transitioning,
        requestedOwner: owner,
      ),
    );
    if (decision case RejectOutput(:final reason)) {
      _logAcquireRejected(target, owner, 'policy:${reason.name}');
      return DeviceOutputRejected(reason);
    }
    final grant = slot.grant;
    if (grant != null &&
        decision is GrantOutput &&
        decision.revokeActiveOwner) {
      slot.transitioning = true;
      slot.gateOpen = false;
      _publish(slot, DeviceOutputControlState.transitioning(target));
      final stopOutcome = await _stop(
        slot,
        DeviceOutputStopReason.ownerPreempted,
      );
      if (stopOutcome == BleOutputStopOutcome.targetUnavailable) {
        slot.transitioning = false;
        _markTargetUnavailable(slot);
        return const DeviceOutputRejected(
          DeviceOutputRejectionReason.targetUnavailable,
        );
      }
      if (!_stopSucceeded(stopOutcome)) {
        slot.transitioning = false;
        _publish(
          slot,
          DeviceOutputControlState.revoked(
            target,
            DeviceOutputRevocationReason.safetyStopFailed,
          ),
        );
        return const DeviceOutputRejected(
          DeviceOutputRejectionReason.safetyStopFailed,
        );
      }
      _invalidate(slot);
      slot.transitioning = false;
      slot.gateOpen = true;
    }
    // A request can spend time awaiting an owner-preemption safety stop.
    // Check immediately before signing the grant so a later higher-priority
    // (or same-priority newer) request cannot receive a transient old grant.
    if (canIssueGrant != null && !canIssueGrant()) {
      _publish(slot, DeviceOutputControlState.idle(slot.target));
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.policyRejected,
      );
    }
    final issued = _issueGrant(slot, owner);
    return DeviceOutputGranted(issued);
  }

  void _logAcquireRejected(
    DeviceSignalControlTarget target,
    DeviceOutputOwner owner,
    String detail,
  ) {
    AppLogger().warning(
      '[Output-Arbitration] reject in manager '
      'owner=${owner.name} target=${target.key} detail=$detail',
    );
  }

  Future<void> releaseOutput(DeviceOutputGrant grant) async {
    _requests.removeWhere(
      (_, request) =>
          request._grantedId != null && identical(request._grantedId, grant.id),
    );
    final slot = _slots[grant.target.key];
    if (slot == null || !slot.isActive(grant)) return;
    slot.transitioning = true;
    slot.gateOpen = false;
    _invalidate(slot);
    _publish(slot, DeviceOutputControlState.transitioning(slot.target));
    final stopped = await _stop(slot, DeviceOutputStopReason.released);
    slot.transitioning = false;
    if (_stopSucceeded(stopped)) {
      slot.gateOpen = true;
      _publish(slot, DeviceOutputControlState.idle(slot.target));
    } else if (stopped == BleOutputStopOutcome.targetUnavailable) {
      _markTargetUnavailable(slot);
    } else {
      _markSafetyStopFailed(slot);
    }
  }

  DeviceOutputControlState stateOf(DeviceSignalControlTarget target) =>
      _slots[target.key]?.state ?? DeviceOutputControlState.unavailable(target);

  DeviceOutputDomainAvailability outputDomainOf({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    final key = '$logicalDeviceId#$connectionSessionId';
    if (_invalidatedSessions.contains(key)) {
      return const DeviceOutputDomainUnavailable(
        DeviceOutputDomainUnavailableReason.outputInvalidated,
      );
    }
    final slot = _slots[key];
    if (slot == null) {
      return const DeviceOutputDomainUnavailable(
        DeviceOutputDomainUnavailableReason.slotMissing,
      );
    }
    if (slot.transitioning || slot.productConflict) {
      return const DeviceOutputDomainUnavailable(
        DeviceOutputDomainUnavailableReason.stopPending,
      );
    }
    if (!slot.gateOpen) {
      return const DeviceOutputDomainUnavailable(
        DeviceOutputDomainUnavailableReason.safetyStopFailed,
      );
    }
    return const DeviceOutputDomainReady();
  }

  Stream<DeviceOutputDomainAvailability> watchOutputDomain({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    final key = '$logicalDeviceId#$connectionSessionId';
    late final StreamController<DeviceOutputDomainAvailability> controller;
    StreamSubscription<DeviceOutputDomainAvailability>? subscription;
    controller = StreamController<DeviceOutputDomainAvailability>.broadcast(
      onListen: () {
        // A StreamProvider may detach and reattach while its target family
        // changes during a disconnect. Keep this boundary broadcast and
        // asynchronous: a synchronous initial value can otherwise mutate the
        // Riverpod dependency graph while it is being iterated.
        if (subscription != null) return;
        final initial = outputDomainOf(
          logicalDeviceId: logicalDeviceId,
          connectionSessionId: connectionSessionId,
        );
        if (_disposed || controller.isClosed) return;
        subscription = _domainController(
          key,
        ).stream.listen(controller.add, onError: controller.addError);
        // This outer broadcast controller is asynchronous. Capturing and
        // enqueueing its initial snapshot here preserves first-listener
        // semantics without synchronously notifying Riverpod.
        controller.add(initial);
      },
      onCancel: () {
        final active = subscription;
        subscription = null;
        if (active != null) unawaited(active.cancel());
      },
    );
    return controller.stream;
  }

  Stream<DeviceOutputControlState> watch(DeviceSignalControlTarget target) {
    late final StreamController<DeviceOutputControlState> controller;
    StreamSubscription<DeviceOutputControlState>? subscription;
    controller = StreamController<DeviceOutputControlState>.broadcast(
      onListen: () {
        if (subscription != null) return;
        final initial = stateOf(target);
        if (_disposed || controller.isClosed) return;
        subscription = _stateController(
          target,
        ).stream.listen(controller.add, onError: controller.addError);
        controller.add(initial);
      },
      onCancel: () {
        final active = subscription;
        subscription = null;
        if (active != null) unawaited(active.cancel());
      },
    );
    return controller.stream;
  }

  Future<DeviceOutputStopOutcome> terminateTarget(
    DeviceSignalControlTarget target,
  ) async {
    final slot = _slots[target.key];
    if (slot == null) {
      return const DeviceOutputAlreadyInactive();
    }
    if (!slot.gateOpen) {
      final status = _outputStopRegistry.statusOf(
        BleDeviceOutputTarget(
          logicalDeviceId: target.logicalDeviceId,
          connectionSessionId: target.connectionSessionId,
        ),
      );
      if (status == BleOutputStopSessionStatus.pending) {
        return _toTerminationOutcome(
          await _stop(
            slot,
            DeviceOutputStopReason.disconnectRequested,
            cancelFrame: false,
          ),
        );
      }
      return const DeviceOutputAlreadyInactive();
    }
    slot.gateOpen = false;
    slot.transitioning = true;
    _invalidate(slot);
    _publish(
      slot,
      DeviceOutputControlState.revoked(
        target,
        DeviceOutputRevocationReason.targetUnavailable,
      ),
    );
    final stopped = await _stop(
      slot,
      DeviceOutputStopReason.disconnectRequested,
    );
    slot.transitioning = false;
    if (stopped != BleOutputStopOutcome.safetyStopFailed) {
      return _toTerminationOutcome(stopped);
    }
    _publish(
      slot,
      DeviceOutputControlState.revoked(
        target,
        DeviceOutputRevocationReason.safetyStopFailed,
      ),
    );
    return const DeviceOutputSafetyStopFailed();
  }

  DeviceOutputStopOutcome _toTerminationOutcome(
    BleOutputStopOutcome outcome,
  ) => switch (outcome) {
    BleOutputStopOutcome.stopped => const DeviceOutputStopped(),
    BleOutputStopOutcome.alreadyInactive => const DeviceOutputAlreadyInactive(),
    BleOutputStopOutcome.targetUnavailable =>
      const DeviceOutputTargetUnavailable(),
    BleOutputStopOutcome.safetyStopFailed =>
      const DeviceOutputSafetyStopFailed(),
  };

  Future<DeviceOutputStopOutcome> terminateExactSession({
    required String logicalDeviceId,
    required int expectedConnectionSessionId,
  }) async {
    final target = DeviceSignalControlTarget(
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: expectedConnectionSessionId,
    );
    return terminateTarget(target);
  }

  /// Internal session-shutdown entry point.  Each active exact session keeps
  /// its own stop ordering; a failure on one device must not skip safety
  /// cleanup for another device.
  Future<void> terminateAllSessions() async {
    final targets = _slots.values
        .map((slot) => slot.target)
        .toList(growable: false);
    await Future.wait(
      targets.map(
        (target) => terminateExactSession(
          logicalDeviceId: target.logicalDeviceId,
          expectedConnectionSessionId: target.connectionSessionId,
        ),
      ),
    );
  }

  void setProductConflictFence({
    required Iterable<DeviceExactSessionKey> keys,
    required bool active,
  }) {
    for (final key in keys) {
      final slot = _slots[key.value];
      if (slot == null) continue;
      if (!active) {
        // Catalog may become conflict-free before the asynchronous safety
        // stop settles. Remember that release intent so the same completion
        // can reopen only after a successful, still-current convergence.
        slot.conflictReleaseRequested = true;
        _tryClearProductConflictFence(slot);
        continue;
      }
      // A renewed conflict supersedes a previously requested release. The
      // already-active fence remains closed; do not start a duplicate stop.
      if (slot.productConflict) {
        slot.conflictReleaseRequested = false;
        continue;
      }
      slot.productConflict = true;
      slot.conflictStopSucceeded = false;
      slot.conflictReleaseRequested = false;
      slot.gateOpen = false;
      _invalidate(slot);
      _publish(
        slot,
        DeviceOutputControlState.revoked(
          slot.target,
          DeviceOutputRevocationReason.productConflict,
        ),
      );
      _publishDomain(slot.target.key);
      unawaited(_completeProductConflictStop(slot));
    }
  }

  Future<void> _completeProductConflictStop(_TargetControlSlot slot) async {
    final stopped = await _stop(slot, DeviceOutputStopReason.productConflict);
    if (!slot.productConflict) return;
    if (_stopSucceeded(stopped)) {
      slot.conflictStopSucceeded = true;
      _tryClearProductConflictFence(slot);
      _publishDomain(slot.target.key);
      return;
    }
    if (stopped == BleOutputStopOutcome.targetUnavailable) {
      _markTargetUnavailable(slot);
      return;
    }
    _publish(
      slot,
      DeviceOutputControlState.revoked(
        slot.target,
        DeviceOutputRevocationReason.safetyStopFailed,
      ),
    );
  }

  void _tryClearProductConflictFence(_TargetControlSlot slot) {
    if (!slot.productConflict ||
        !slot.conflictReleaseRequested ||
        !slot.conflictStopSucceeded ||
        _slots[slot.target.key] != slot ||
        _invalidatedSessions.contains(slot.target.key)) {
      return;
    }
    final stopStatus = _outputStopRegistry.statusOf(
      BleDeviceOutputTarget(
        logicalDeviceId: slot.target.logicalDeviceId,
        connectionSessionId: slot.target.connectionSessionId,
      ),
    );
    if (stopStatus != BleOutputStopSessionStatus.ready) return;
    slot.productConflict = false;
    slot.conflictReleaseRequested = false;
    slot.gateOpen = true;
    _publish(slot, DeviceOutputControlState.idle(slot.target));
  }

  Future<void> handleTargetLifecycle(
    BleOutputTargetLifecycleEvent event,
  ) async {
    final target = _toDeviceTarget(event.target);
    switch (event) {
      case BleOutputTargetReady():
        AppLogger().debug(
          '[Output-Arbitration] target ready received '
          'target=${target.key} '
          'invalidated=${_invalidatedSessions.contains(target.key)} '
          'slotExists=${_slots.containsKey(target.key)} '
          'invalidatedKeys=${_invalidatedSessions.join(',')}',
        );
        if (_invalidatedSessions.contains(target.key)) {
          AppLogger().warning(
            '[Output-Arbitration] ready ignored: stale-invalidated-key '
            'target=${target.key} '
            'slotExists=${_slots.containsKey(target.key)} '
            'invalidatedKeys=${_invalidatedSessions.join(',')}',
          );
          _publishDomain(target.key);
          return;
        }
        final adapter = _adapterFactory.create(event.target);
        if (adapter == null) {
          _publishUnavailable(target);
          return;
        }
        final stopStatus = _outputStopRegistry.statusOf(event.target);
        if (stopStatus == BleOutputStopSessionStatus.outputInvalidated) {
          _invalidatedSessions.add(target.key);
          _publishUnavailable(target);
          _publishDomain(target.key);
          return;
        }
        if (_slots.containsKey(target.key)) return;
        final slot = _TargetControlSlot(target, adapter);
        _slots[target.key] = slot;
        _bindStopStatus(slot, event.target);
        slot.observesExternalStop =
            stopStatus != BleOutputStopSessionStatus.ready;
        _applyStopStatus(slot, stopStatus);
        _publishDomain(target.key);
      case BleOutputTargetInvalidated():
        AppLogger().warning(
          '[Output-Arbitration] target invalidated '
          'target=${target.key} reason=${event.reason.name} '
          'slotExists=${_slots.containsKey(target.key)}',
        );
        _outputStopRegistry.markOutputInvalidated(event.target);
        _invalidatedSessions.add(target.key);
        AppLogger().debug(
          '[Output-Arbitration] invalidated target recorded '
          'target=${target.key} '
          'invalidatedKeys=${_invalidatedSessions.join(',')}',
        );
        await _stopStatusSubscriptions.remove(target.key)?.cancel();
        final slot = _slots.remove(target.key);
        if (slot != null) {
          slot.gateOpen = false;
          _invalidate(slot);
          await _stop(slot, DeviceOutputStopReason.sessionInvalidated);
        }
        _publishUnavailable(target, revision: slot?.revision);
        _publishDomain(target.key);
    }
  }

  void _bindStopStatus(_TargetControlSlot slot, BleDeviceOutputTarget target) {
    _stopStatusSubscriptions.remove(slot.target.key)?.cancel();
    _stopStatusSubscriptions[slot.target.key] = _outputStopRegistry
        .watchStatus(target)
        .listen((status) {
          if (!identical(_slots[slot.target.key], slot)) return;
          if (!slot.observesExternalStop) return;
          _applyStopStatus(slot, status);
        });
  }

  void _applyStopStatus(
    _TargetControlSlot slot,
    BleOutputStopSessionStatus status,
  ) {
    switch (status) {
      case BleOutputStopSessionStatus.ready:
        if (slot.stopStatusBlocked) {
          slot.stopStatusBlocked = false;
          slot.transitioning = false;
          slot.gateOpen = true;
          _publish(slot, DeviceOutputControlState.idle(slot.target));
        } else if (slot.revision == 0) {
          _publish(slot, slot.state);
        }
      case BleOutputStopSessionStatus.pending:
        slot.stopStatusBlocked = true;
        slot.transitioning = true;
        slot.gateOpen = false;
        _publish(slot, DeviceOutputControlState.transitioning(slot.target));
      case BleOutputStopSessionStatus.safetyStopFailed:
        slot.stopStatusBlocked = true;
        _markSafetyStopFailed(slot);
      case BleOutputStopSessionStatus.outputInvalidated:
        _markTargetUnavailable(slot);
    }
  }

  Future<DeviceOutputSubmissionResult> _submit(
    DeviceOutputGrant grant,
    DeviceSignalFrame frame,
  ) async {
    final slot = _slots[grant.target.key];
    if (slot == null) return _targetUnavailable();
    if (!slot.isActive(grant)) return _grantRevoked();
    if (!_isValid(frame)) return _invalidFrame();
    // Schedulers emit a complete logical frame so multi-motor devices receive
    // both channels together. A single-motor target must be allowed to ignore
    // a zero-strength placeholder for its absent channel (for example MIO
    // receives `{swing: 0, vibration: n}`). A non-zero value for an absent
    // channel remains an explicit unsupported-output error.
    if (!frame.levels.entries
        .where((entry) => entry.value != 0)
        .every((entry) => slot.adapter.supportedChannels.contains(entry.key))) {
      return _unsupportedChannel();
    }
    final result = await _scheduleFrame(slot, grant, frame);
    return switch (result) {
      DeviceOutputAdapterSubmitted() =>
        const DeviceOutputSubmissionResult.accepted(),
      DeviceOutputAdapterTargetUnavailable() => _targetUnavailable(),
      DeviceOutputAdapterSafetyStopFailed() => _safetyStopFailed(),
    };
  }

  Future<DeviceOutputSubmissionResult> _submitIdle(
    DeviceOutputGrant grant,
  ) async {
    final slot = _slots[grant.target.key];
    if (slot == null) return _targetUnavailable();
    if (!slot.isActive(grant)) return _grantRevoked();
    slot.cancelFrame();
    final outcome = await _stop(
      slot,
      DeviceOutputStopReason.idleRequested,
      cancelFrame: false,
    );
    return switch (outcome) {
      BleOutputStopOutcome.stopped || BleOutputStopOutcome.alreadyInactive =>
        const DeviceOutputSubmissionResult.accepted(),
      BleOutputStopOutcome.targetUnavailable => () {
        _markTargetUnavailable(slot);
        return _targetUnavailable();
      }(),
      BleOutputStopOutcome.safetyStopFailed => () {
        _markSafetyStopFailed(slot);
        return _safetyStopFailed();
      }(),
    };
  }

  DeviceOutputGrant _issueGrant(
    _TargetControlSlot slot,
    DeviceOutputOwner owner,
  ) {
    final id = DeviceOutputGrantId();
    final grant = DeviceOutputGrant.internal(
      id: id,
      target: slot.target,
      owner: owner,
      output: _ManagerOutput(this, slot.target, owner, id),
    );
    slot.grant = grant;
    slot.gateOpen = true;
    _publish(slot, DeviceOutputControlState.granted(grant));
    return grant;
  }

  bool _isValid(DeviceSignalFrame frame) =>
      frame.levels.isNotEmpty &&
      frame.levels.values.every((value) => value >= 0 && value <= 100) &&
      (frame.durationMs == null || frame.durationMs! > 0) &&
      (frame.delayMs == null || frame.delayMs! >= 0);

  Future<DeviceOutputAdapterSubmissionResult> _scheduleFrame(
    _TargetControlSlot slot,
    DeviceOutputGrant grant,
    DeviceSignalFrame frame,
  ) async {
    final previous = slot.frame;
    previous?.cancel();
    final previousWasStarted = previous?.started ?? false;
    final task = _ScheduledFrame(
      grant: grant,
      frame: DeviceSignalFrame(levels: frame.levels),
      generation: ++slot.nextFrameGeneration,
    );
    slot.frame = task;

    final acceptedAt = _clock.now;
    final delay = Duration(milliseconds: frame.delayMs ?? 0);
    // A continuous, immediately-starting refresh replaces the sender's
    // current frame directly. Stopping it in between cancels the sender's
    // 200ms write tick, so a controller scheduler at the same cadence can
    // repeatedly emit only zero-strength safety frames and never reach the
    // peripheral with its non-zero frame.
    //
    // A delayed replacement is different: the existing frame must be stopped
    // before the requested delay begins, otherwise it would keep running
    // during the gap. The queued start below remains ordered after that stop.
    if (previousWasStarted && delay > Duration.zero) {
      unawaited(_stopReplacedFrame(slot));
    }

    final duration =
        frame.durationMs == null
            ? null
            : Duration(milliseconds: frame.durationMs!);
    task.startAt = acceptedAt + delay;
    task.endAt = duration == null ? null : task.startAt! + duration;
    if (duration != null) {
      task.endTimer = _clock.schedule(delay + duration, () {
        unawaited(_finishScheduledFrame(slot, task));
      });
    }
    if (delay == Duration.zero) {
      final result = await _startScheduledFrame(slot, task);
      if (result is! DeviceOutputAdapterSubmitted) return result;
    } else {
      task.startTimer = _clock.schedule(delay, () {
        unawaited(_startScheduledFrame(slot, task));
      });
    }
    return const DeviceOutputAdapterSubmitted();
  }

  Future<DeviceOutputAdapterSubmissionResult> _startScheduledFrame(
    _TargetControlSlot slot,
    _ScheduledFrame task,
  ) => slot.enqueue(() async {
    if (!identical(slot.frame, task) || !slot.isActive(task.grant)) {
      return const DeviceOutputAdapterTargetUnavailable();
    }
    if (task.endAt != null && _clock.now >= task.endAt!) {
      slot.frame = null;
      return const DeviceOutputAdapterSubmitted();
    }
    final remaining = task.endAt == null ? null : task.endAt! - _clock.now;
    if (remaining != null && remaining <= Duration.zero) {
      slot.frame = null;
      return const DeviceOutputAdapterSubmitted();
    }
    final result = await slot.adapter.submit(
      dispatch: DeviceOutputDispatch(
        frame: DeviceSignalFrame(
          levels: task.frame.levels,
          durationMs: remaining?.inMilliseconds,
          // The Manager already waited for startAt. Protocol delay is always
          // zero so a queued Router write cannot restart the logical window.
          delayMs: 0,
        ),
        deadline: task.endAt,
        frameGeneration: task.generation,
        isStillCurrent:
            () =>
                identical(slot.frame, task) &&
                slot.isActive(task.grant) &&
                task.generation == slot.nextFrameGeneration &&
                (task.endAt == null || _clock.now < task.endAt!),
        onOutputWriteFailed: () => _handleOutputWriteFailed(slot, task),
      ),
      owner: task.grant.owner,
    );
    if (result is DeviceOutputAdapterSubmitted) {
      task.started = true;
    } else if (result is DeviceOutputAdapterTargetUnavailable) {
      _markTargetUnavailable(slot);
    } else {
      _markSafetyStopFailed(slot);
    }
    return result;
  });

  Future<void> _stopReplacedFrame(_TargetControlSlot slot) async {
    final outcome = await _stop(
      slot,
      DeviceOutputStopReason.idleRequested,
      cancelFrame: false,
    );
    if (outcome == BleOutputStopOutcome.targetUnavailable) {
      _markTargetUnavailable(slot);
    } else if (outcome == BleOutputStopOutcome.safetyStopFailed &&
        slot.gateOpen) {
      _markSafetyStopFailed(slot);
    }
  }

  Future<void> _finishScheduledFrame(
    _TargetControlSlot slot,
    _ScheduledFrame task,
  ) async {
    if (!identical(slot.frame, task) || !task.started) return;
    final outcome = await _stop(slot, DeviceOutputStopReason.idleRequested);
    if (!identical(slot.frame, task)) return;
    if (outcome == BleOutputStopOutcome.stopped) {
      slot.frame = null;
    } else if (outcome == BleOutputStopOutcome.targetUnavailable) {
      _markTargetUnavailable(slot);
    } else {
      _markSafetyStopFailed(slot);
    }
  }

  Future<BleOutputStopOutcome> _stop(
    _TargetControlSlot slot,
    DeviceOutputStopReason reason, {
    bool cancelFrame = true,
  }) async {
    final target = BleDeviceOutputTarget(
      logicalDeviceId: slot.target.logicalDeviceId,
      connectionSessionId: slot.target.connectionSessionId,
    );
    final begun = _outputStopRegistry.beginStop(
      target,
      reason: _toBleStopReason(reason),
    );
    try {
      if (cancelFrame) slot.cancelFrame();
      if (begun case BleOutputStopStarted(:final ticket, :final operation)) {
        await slot.enqueue(() async {
          try {
            slot.adapter.stop(
              DeviceOutputStopRequest(
                reason: reason,
                ticket: ticket,
                reportCompletion:
                    (result) =>
                        _outputStopRegistry.completeStop(ticket, result),
              ),
            );
          } catch (_) {
            _outputStopRegistry.completeStop(
              ticket,
              BleOutputStopExecutionResult.failed,
            );
          }
        });
        return _outputStopRegistry.awaitOutcome(operation);
      }
      if (begun case BleOutputStopAlreadyPending(:final operation)) {
        return _outputStopRegistry.awaitOutcome(operation);
      }
      if (begun case BleOutputStopImmediatelyFinished(:final outcome)) {
        return outcome;
      }
      return BleOutputStopOutcome.safetyStopFailed;
    } catch (_) {
      return BleOutputStopOutcome.safetyStopFailed;
    }
  }

  BleOutputStopReason _toBleStopReason(
    DeviceOutputStopReason reason,
  ) => switch (reason) {
    DeviceOutputStopReason.idleRequested => BleOutputStopReason.idleRequested,
    DeviceOutputStopReason.released => BleOutputStopReason.released,
    DeviceOutputStopReason.ownerPreempted => BleOutputStopReason.ownerPreempted,
    DeviceOutputStopReason.disconnectRequested =>
      BleOutputStopReason.disconnectRequested,
    DeviceOutputStopReason.sessionInvalidated =>
      BleOutputStopReason.sessionInvalidated,
    DeviceOutputStopReason.productConflict =>
      BleOutputStopReason.productConflict,
    DeviceOutputStopReason.outputWriteFailed =>
      BleOutputStopReason.outputWriteFailed,
  };

  bool _stopSucceeded(BleOutputStopOutcome outcome) =>
      outcome == BleOutputStopOutcome.stopped ||
      outcome == BleOutputStopOutcome.alreadyInactive;

  void _invalidate(_TargetControlSlot slot) {
    slot.cancelFrame();
    final grant = slot.grant;
    if (grant != null) {
      _requests.removeWhere(
        (_, request) =>
            request._grantedId != null &&
            identical(request._grantedId, grant.id),
      );
    }
    slot.grant = null;
  }

  void _revokeForOutputFailure(_TargetControlSlot slot) {
    slot.cancelFrame();
    slot.gateOpen = false;
    slot.transitioning = false;
    _invalidate(slot);
    _publish(
      slot,
      DeviceOutputControlState.revoked(
        slot.target,
        DeviceOutputRevocationReason.outputWriteFailed,
      ),
    );
  }

  void _handleOutputWriteFailed(_TargetControlSlot slot, _ScheduledFrame task) {
    if (_slots[slot.target.key] != slot ||
        slot.writeFailureHandled ||
        !slot.isActive(task.grant)) {
      return;
    }
    slot.writeFailureHandled = true;
    _revokeForOutputFailure(slot);
    unawaited(_completeOutputWriteFailure(slot));
  }

  Future<void> _completeOutputWriteFailure(_TargetControlSlot slot) async {
    final outcome = await _stop(slot, DeviceOutputStopReason.outputWriteFailed);
    if (outcome == BleOutputStopOutcome.stopped ||
        outcome == BleOutputStopOutcome.alreadyInactive) {
      if (_slots[slot.target.key] != slot) return;
      slot.transitioning = false;
      slot.gateOpen = true;
      slot.writeFailureHandled = false;
      _publish(slot, DeviceOutputControlState.idle(slot.target));
    } else if (outcome == BleOutputStopOutcome.targetUnavailable) {
      _markTargetUnavailable(slot);
    } else {
      _markSafetyStopFailed(slot);
    }
  }

  void _markTargetUnavailable(_TargetControlSlot slot) {
    slot.gateOpen = false;
    slot.transitioning = false;
    _invalidate(slot);
    _slots.remove(slot.target.key);
    _publishUnavailable(slot.target, revision: slot.revision);
    _publishDomain(slot.target.key);
  }

  void _markSafetyStopFailed(_TargetControlSlot slot) {
    slot.gateOpen = false;
    slot.transitioning = false;
    _invalidate(slot);
    _publish(
      slot,
      DeviceOutputControlState.revoked(
        slot.target,
        DeviceOutputRevocationReason.safetyStopFailed,
      ),
    );
  }

  void _publish(_TargetControlSlot slot, DeviceOutputControlState state) {
    if (_disposed) return;
    final previous = _lastPublishedStates[slot.target.key];
    if (previous != null && _sameControlState(previous, state)) return;
    slot.revision += 1;
    final published = state.withRevision(slot.revision);
    slot.state = published;
    _lastPublishedStates[slot.target.key] = published;
    // The synchronous state transition remains the Manager's authoritative
    // fact. Only observer delivery is deferred so Riverpod never has its
    // dependency graph mutated in the middle of a rebuild.
    _publishDomain(slot.target.key);
    _watchSerial.run(() {
      if (!_disposed) _stateController(slot.target).add(published);
    });
  }

  StreamController<DeviceOutputControlState> _stateController(
    DeviceSignalControlTarget target,
  ) => _states.putIfAbsent(
    target.key,
    () => StreamController<DeviceOutputControlState>.broadcast(),
  );

  StreamController<DeviceOutputDomainAvailability> _domainController(
    String key,
  ) => _domains.putIfAbsent(
    key,
    () => StreamController<DeviceOutputDomainAvailability>.broadcast(),
  );

  void _publishDomain(String key) {
    if (_disposed) return;
    final parts = key.lastIndexOf('#');
    if (parts < 1) return;
    final sessionId = int.tryParse(key.substring(parts + 1));
    if (sessionId == null) return;
    final availability = outputDomainOf(
      logicalDeviceId: key.substring(0, parts),
      connectionSessionId: sessionId,
    );
    final previous = _lastPublishedDomains[key];
    if (_sameDomainAvailability(previous, availability)) return;
    _lastPublishedDomains[key] = availability;
    _watchSerial.run(() {
      if (!_disposed) _domainController(key).add(availability);
    });
  }

  void _publishUnavailable(DeviceSignalControlTarget target, {int? revision}) {
    if (_disposed) return;
    final state = DeviceOutputControlState.unavailable(
      target,
      revision: revision == null ? 0 : revision + 1,
    );
    final previous = _lastPublishedStates[target.key];
    if (previous != null && _sameControlState(previous, state)) return;
    _lastPublishedStates[target.key] = state;
    _watchSerial.run(() {
      if (!_disposed) _stateController(target).add(state);
    });
  }

  bool _sameControlState(
    DeviceOutputControlState left,
    DeviceOutputControlState right,
  ) =>
      left.target == right.target &&
      left.status == right.status &&
      left.activeOwner == right.activeOwner &&
      identical(left.activeGrantId, right.activeGrantId) &&
      left.revocationReason == right.revocationReason;

  bool _sameDomainAvailability(
    DeviceOutputDomainAvailability? left,
    DeviceOutputDomainAvailability right,
  ) => switch ((left, right)) {
    (DeviceOutputDomainReady(), DeviceOutputDomainReady()) => true,
    (
      DeviceOutputDomainUnavailable(reason: final leftReason),
      DeviceOutputDomainUnavailable(reason: final rightReason),
    ) =>
      leftReason == rightReason,
    _ => false,
  };

  static DeviceSignalControlTarget _toDeviceTarget(
    BleDeviceOutputTarget target,
  ) => DeviceSignalControlTarget(
    logicalDeviceId: target.logicalDeviceId,
    connectionSessionId: target.connectionSessionId,
  );
}

/// A tiny FIFO used solely for deferred observer notifications. State and the
/// initial watch snapshot remain synchronous; later notifications are deferred
/// so they cannot mutate Riverpod's dependency graph during a provider flush.
class _ControlWatchSerialExecutor {
  final Queue<void Function()> _pending = Queue<void Function()>();
  var _scheduled = false;
  var _closed = false;

  void run(void Function() action) {
    if (_closed) return;
    _pending.add(action);
    if (_scheduled) return;
    _scheduled = true;
    Future<void>.microtask(_drain);
  }

  void _drain() {
    if (_closed) {
      _scheduled = false;
      return;
    }
    try {
      while (_pending.isNotEmpty) {
        _pending.removeFirst()();
      }
    } finally {
      _scheduled = false;
      // A listener can enqueue a later notification while the final callback
      // is completing. Schedule a fresh asynchronous drain for it instead of
      // publishing into Riverpod's active dependency traversal.
      if (!_closed && _pending.isNotEmpty) {
        _scheduled = true;
        Future<void>.microtask(_drain);
      }
    }
  }

  void close() {
    _closed = true;
    _pending.clear();
  }
}

class _ManagerOutput implements DeviceSignalOutput {
  const _ManagerOutput(this._manager, this._target, this._owner, this._id);
  final DeviceControlManager _manager;
  final DeviceSignalControlTarget _target;
  final DeviceOutputOwner _owner;
  final DeviceOutputGrantId _id;

  DeviceOutputGrant? _grant() {
    final slot = _manager._slots[_target.key];
    final grant = slot?.grant;
    if (grant == null || grant.owner != _owner || !identical(grant.id, _id)) {
      return null;
    }
    return grant;
  }

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) {
    final grant = _grant();
    return grant == null
        ? Future.value(_grantRevoked())
        : _manager._submit(grant, frame);
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() {
    final grant = _grant();
    return grant == null
        ? Future.value(_grantRevoked())
        : _manager._submitIdle(grant);
  }
}

class _TargetControlSlot {
  _TargetControlSlot(this.target, this.adapter)
    : state = DeviceOutputControlState.idle(target);
  final DeviceSignalControlTarget target;
  final DeviceLogicalOutputAdapter adapter;
  DeviceOutputGrant? grant;
  _ScheduledFrame? frame;
  Future<void> _writeTail = Future<void>.value();
  var gateOpen = true;
  var transitioning = false;
  var productConflict = false;
  var conflictStopSucceeded = false;
  var conflictReleaseRequested = false;
  var stopStatusBlocked = false;
  var observesExternalStop = false;
  var nextFrameGeneration = 0;
  var writeFailureHandled = false;
  var revision = 0;
  DeviceOutputControlState state;

  bool isActive(DeviceOutputGrant grant) => gateOpen && state.isActive(grant);

  Future<T> enqueue<T>(Future<T> Function() action) {
    final result = _writeTail.then((_) => action());
    _writeTail = result.then<void>((_) {}, onError: (_, _) {});
    return result;
  }

  void cancelFrame() {
    frame?.cancel();
    frame = null;
  }
}

class _ScheduledFrame {
  _ScheduledFrame({
    required this.grant,
    required this.frame,
    required this.generation,
  });

  final DeviceOutputGrant grant;
  final DeviceSignalFrame frame;
  final int generation;
  Timer? startTimer;
  Timer? endTimer;
  Duration? startAt;
  Duration? endAt;
  var started = false;

  void cancel() {
    startTimer?.cancel();
    endTimer?.cancel();
  }
}

final class _ManagedOutputRequest implements DeviceOutputRequest {
  _ManagedOutputRequest({
    required this.target,
    required this.owner,
    required this.generation,
    required Future<DeviceOutputCancelResult> Function() onCancel,
  }) : _onCancel = onCancel;

  final DeviceSignalControlTarget target;
  final DeviceOutputOwner owner;

  /// Monotonic request generation used as the last-arrival tie-breaker.
  final int generation;
  final Future<DeviceOutputCancelResult> Function() _onCancel;
  final Completer<DeviceOutputGrantResult> _result = Completer();
  final Completer<void> _cancelSignal = Completer();
  DeviceOutputGrantId? _grantedId;
  var _cancelled = false;
  var _superseded = false;
  var _completed = false;
  var _driving = false;

  @override
  Future<DeviceOutputGrantResult> get result => _result.future;

  @override
  Future<DeviceOutputCancelResult> cancel() => _onCancel();

  void _complete(DeviceOutputGrantResult value) {
    if (_completed) return;
    _completed = true;
    if (value case DeviceOutputGranted(:final grant)) {
      _grantedId = grant.id;
    }
    _result.complete(value);
  }
}

final class _PendingOutputRequest {
  const _PendingOutputRequest(this.key, this.request);

  final String key;
  final _ManagedOutputRequest request;
}

DeviceOutputSubmissionResult _targetUnavailable() =>
    DeviceOutputSubmissionResult.rejected(
      DeviceOutputSubmissionStatus.targetUnavailable,
    );
DeviceOutputSubmissionResult _grantRevoked() =>
    DeviceOutputSubmissionResult.rejected(
      DeviceOutputSubmissionStatus.grantRevoked,
    );
DeviceOutputSubmissionResult _invalidFrame() =>
    DeviceOutputSubmissionResult.rejected(
      DeviceOutputSubmissionStatus.invalidFrame,
    );
DeviceOutputSubmissionResult _unsupportedChannel() =>
    DeviceOutputSubmissionResult.rejected(
      DeviceOutputSubmissionStatus.unsupportedChannel,
    );
DeviceOutputSubmissionResult _safetyStopFailed() =>
    DeviceOutputSubmissionResult.rejected(
      DeviceOutputSubmissionStatus.safetyStopFailed,
    );

final deviceControlManagerProvider = Provider<DeviceControlManager>((ref) {
  final manager = DeviceControlManager(
    adapterFactory: RouterDeviceLogicalOutputAdapterFactory(
      ref.watch(bleDeviceOutputRouterProvider),
    ),
    outputStopRegistry:
        ref.watch(bleConnectionRegistryProvider).outputStopRegistry,
  );
  final registry = ref.watch(bleConnectionRegistryProvider);
  final subscription = registry.outputTargetLifecycle.listen((event) {
    unawaited(manager.handleTargetLifecycle(event));
  });
  for (final target in registry.outputTargetsSnapshot) {
    unawaited(manager.handleTargetLifecycle(BleOutputTargetReady(target)));
  }
  ref.onDispose(() {
    unawaited(subscription.cancel());
    unawaited(manager.dispose());
  });
  return manager;
});
