import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import '../../../../core/bluetooth/ble_output_stop_registry.dart';
import 'device_control_actions.dart';
import 'device_logical_output_adapter.dart';
import 'device_output_arbitration_policy.dart';
import 'device_signal_control_registry.dart';
import 'device_signal_output_port.dart';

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
class DeviceControlManager implements DeviceControlActions {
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
  final Set<String> _invalidatedSessions = <String>{};

  Future<void> dispose() async {
    for (final slot in _slots.values) {
      slot.gateOpen = false;
      slot.cancelFrame();
    }
    await Future.wait(_states.values.map((controller) => controller.close()));
    await Future.wait(_domains.values.map((controller) => controller.close()));
    _states.clear();
    _domains.clear();
    _slots.clear();
  }

  @override
  Future<DeviceOutputGrantResult> acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  }) async {
    final slot = _slots[target.key];
    if (slot == null) {
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.outputDomainUnavailable,
      );
    }
    if (slot.productConflict) {
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.targetUnavailable,
      );
    }
    if (!slot.gateOpen) {
      return const DeviceOutputRejected(
        DeviceOutputRejectionReason.safetyStopFailed,
      );
    }
    if (slot.transitioning) {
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
      if (stopOutcome != BleOutputStopOutcome.stopped) {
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
    final issued = _issueGrant(slot, owner);
    return DeviceOutputGranted(issued);
  }

  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async {
    final slot = _slots[grant.target.key];
    if (slot == null || !slot.isActive(grant)) return;
    slot.transitioning = true;
    slot.gateOpen = false;
    _invalidate(slot);
    _publish(slot, DeviceOutputControlState.transitioning(slot.target));
    final stopped = await _stop(slot, DeviceOutputStopReason.released);
    slot.transitioning = false;
    if (stopped == BleOutputStopOutcome.stopped) {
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
  }) async* {
    final key = '$logicalDeviceId#$connectionSessionId';
    yield outputDomainOf(
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    );
    yield* _domainController(key).stream;
  }

  Stream<DeviceOutputControlState> watch(
    DeviceSignalControlTarget target,
  ) async* {
    yield stateOf(target);
    yield* _stateController(target).stream;
  }

  Future<DeviceOutputStopOutcome> terminateTarget(
    DeviceSignalControlTarget target,
  ) async {
    final slot = _slots[target.key];
    if (slot == null || !slot.gateOpen) {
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
    if (stopped == BleOutputStopOutcome.stopped) {
      return const DeviceOutputStopped();
    }
    if (stopped == BleOutputStopOutcome.targetUnavailable) {
      return const DeviceOutputTargetUnavailable();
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

  void setProductConflictFence({
    required Iterable<DeviceExactSessionKey> keys,
    required bool active,
  }) {
    for (final key in keys) {
      final slot = _slots[key.value];
      if (slot == null) continue;
      if (!active) {
        if (slot.productConflict && slot.conflictStopSucceeded) {
          slot.productConflict = false;
          slot.gateOpen = true;
          _publish(slot, DeviceOutputControlState.idle(slot.target));
        }
        continue;
      }
      slot.productConflict = true;
      slot.conflictStopSucceeded = false;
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
    if (stopped == BleOutputStopOutcome.stopped) {
      slot.conflictStopSucceeded = true;
      _publishDomain(slot.target.key);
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

  Future<void> handleTargetLifecycle(
    BleOutputTargetLifecycleEvent event,
  ) async {
    final target = _toDeviceTarget(event.target);
    switch (event) {
      case BleOutputTargetReady():
        if (_invalidatedSessions.contains(target.key)) {
          _publishDomain(target.key);
          return;
        }
        final adapter = _adapterFactory.create(event.target);
        if (adapter == null) {
          _stateController(
            target,
          ).add(DeviceOutputControlState.unavailable(target));
          return;
        }
        final slot = _TargetControlSlot(target, adapter);
        _slots[target.key] = slot;
        _publish(slot, slot.state);
        _publishDomain(target.key);
      case BleOutputTargetInvalidated():
        _invalidatedSessions.add(target.key);
        final slot = _slots.remove(target.key);
        if (slot != null) {
          slot.gateOpen = false;
          _invalidate(slot);
          await _stop(slot, DeviceOutputStopReason.sessionInvalidated);
        }
        _stateController(
          target,
        ).add(DeviceOutputControlState.unavailable(target));
        _publishDomain(target.key);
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
    if (!frame.levels.keys.every(slot.adapter.supportedChannels.contains)) {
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
    );
    slot.frame = task;

    // Do not leave an already-running frame active during a new frame's
    // delay. The queued start below is ordered after this safety stop.
    if (previousWasStarted) {
      unawaited(_stopReplacedFrame(slot));
    }

    final acceptedAt = _clock.now;
    final delay = Duration(milliseconds: frame.delayMs ?? 0);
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
    final result = await slot.adapter.submit(
      frame: task.frame,
      owner: task.grant.owner,
    );
    if (result is DeviceOutputAdapterSubmitted) {
      task.started = true;
    } else {
      _revokeForOutputFailure(slot);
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
    final begun = _outputStopRegistry.beginStop(target);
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

  void _invalidate(_TargetControlSlot slot) {
    slot.cancelFrame();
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

  void _markTargetUnavailable(_TargetControlSlot slot) {
    slot.gateOpen = false;
    slot.transitioning = false;
    _invalidate(slot);
    _slots.remove(slot.target.key);
    _stateController(
      slot.target,
    ).add(DeviceOutputControlState.unavailable(slot.target));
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
    slot.revision += 1;
    slot.state = state.withRevision(slot.revision);
    _stateController(slot.target).add(slot.state);
    _publishDomain(slot.target.key);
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
    final parts = key.lastIndexOf('#');
    if (parts < 1) return;
    final sessionId = int.tryParse(key.substring(parts + 1));
    if (sessionId == null) return;
    _domainController(key).add(
      outputDomainOf(
        logicalDeviceId: key.substring(0, parts),
        connectionSessionId: sessionId,
      ),
    );
  }

  static DeviceSignalControlTarget _toDeviceTarget(
    BleDeviceOutputTarget target,
  ) => DeviceSignalControlTarget(
    logicalDeviceId: target.logicalDeviceId,
    connectionSessionId: target.connectionSessionId,
  );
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
  _ScheduledFrame({required this.grant, required this.frame});

  final DeviceOutputGrant grant;
  final DeviceSignalFrame frame;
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
