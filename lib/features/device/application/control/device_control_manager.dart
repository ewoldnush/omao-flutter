import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import 'device_control_actions.dart';
import 'device_logical_output_adapter.dart';
import 'device_output_arbitration_policy.dart';
import 'device_signal_control_registry.dart';
import 'device_signal_output_port.dart';

enum DeviceOutputStopReason {
  released,
  ownerPreempted,
  disconnectRequested,
  sessionInvalidated,
  outputWriteFailed,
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

sealed class DeviceOutputTerminationResult {
  const DeviceOutputTerminationResult();
}

class DeviceOutputStopped extends DeviceOutputTerminationResult {
  const DeviceOutputStopped();
}

class DeviceOutputAlreadyInactive extends DeviceOutputTerminationResult {
  const DeviceOutputAlreadyInactive();
}

class DeviceOutputStopFailed extends DeviceOutputTerminationResult {
  const DeviceOutputStopFailed();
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
  }) : _adapterFactory = adapterFactory,
       _arbitrationPolicy = arbitrationPolicy,
       _clock = clock ?? SystemDeviceOutputClock();

  final DeviceLogicalOutputAdapterFactory _adapterFactory;
  final DeviceOutputArbitrationPolicy _arbitrationPolicy;
  final DeviceOutputClock _clock;
  final Map<String, _TargetControlSlot> _slots = {};
  final Map<String, StreamController<DeviceOutputControlState>> _states = {};

  Future<void> dispose() async {
    for (final slot in _slots.values) {
      slot.gateOpen = false;
      slot.cancelFrame();
    }
    await Future.wait(_states.values.map((controller) => controller.close()));
    _states.clear();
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
      final stopped = await _stop(slot, DeviceOutputStopReason.ownerPreempted);
      if (!stopped) {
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
    if (stopped) {
      slot.gateOpen = true;
      _publish(slot, DeviceOutputControlState.idle(slot.target));
    } else {
      _publish(
        slot,
        DeviceOutputControlState.revoked(
          slot.target,
          DeviceOutputRevocationReason.safetyStopFailed,
        ),
      );
    }
  }

  DeviceOutputControlState stateOf(DeviceSignalControlTarget target) =>
      _slots[target.key]?.state ?? DeviceOutputControlState.unavailable(target);

  Stream<DeviceOutputControlState> watch(
    DeviceSignalControlTarget target,
  ) async* {
    yield stateOf(target);
    yield* _stateController(target).stream;
  }

  Future<DeviceOutputTerminationResult> terminateTarget(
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
    if (stopped) return const DeviceOutputStopped();
    _publish(
      slot,
      DeviceOutputControlState.revoked(
        target,
        DeviceOutputRevocationReason.safetyStopFailed,
      ),
    );
    return const DeviceOutputStopFailed();
  }

  Future<void> handleTargetLifecycle(
    BleOutputTargetLifecycleEvent event,
  ) async {
    final target = _toDeviceTarget(event.target);
    switch (event) {
      case BleOutputTargetReady():
        final adapter = _adapterFactory.create(target);
        if (adapter == null) {
          _stateController(
            target,
          ).add(DeviceOutputControlState.unavailable(target));
          return;
        }
        final slot = _TargetControlSlot(target, adapter);
        _slots[target.key] = slot;
        _publish(slot, slot.state);
      case BleOutputTargetInvalidated():
        final slot = _slots.remove(target.key);
        if (slot != null) {
          slot.gateOpen = false;
          _invalidate(slot);
          await _stop(slot, DeviceOutputStopReason.sessionInvalidated);
        }
        _stateController(
          target,
        ).add(DeviceOutputControlState.unavailable(target));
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
    final result = await slot.enqueue(slot.adapter.submitIdle);
    return switch (result) {
      DeviceOutputAdapterSubmitted() =>
        const DeviceOutputSubmissionResult.accepted(),
      DeviceOutputAdapterTargetUnavailable() => _targetUnavailable(),
      DeviceOutputAdapterSafetyStopFailed() => _safetyStopFailed(),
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
    final duration = frame.durationMs == null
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
    await slot.enqueue(() async {
      final result = await slot.adapter.submitIdle();
      if (result is! DeviceOutputAdapterSubmitted && slot.gateOpen) {
        _revokeForOutputFailure(slot);
      }
    });
  }

  Future<void> _finishScheduledFrame(
    _TargetControlSlot slot,
    _ScheduledFrame task,
  ) async {
    await slot.enqueue(() async {
      if (!identical(slot.frame, task) || !task.started) return;
      final result = await slot.adapter.submitIdle();
      if (result is DeviceOutputAdapterSubmitted) {
        slot.frame = null;
      } else {
        _revokeForOutputFailure(slot);
      }
    });
  }

  Future<bool> _stop(
    _TargetControlSlot slot,
    DeviceOutputStopReason reason,
  ) async {
    try {
      slot.cancelFrame();
      return await slot.enqueue(() => slot.adapter.stop(reason: reason))
          is DeviceOutputStopSucceeded;
    } catch (_) {
      return false;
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

  void _publish(_TargetControlSlot slot, DeviceOutputControlState state) {
    slot.state = state;
    _stateController(slot.target).add(state);
  }

  StreamController<DeviceOutputControlState> _stateController(
    DeviceSignalControlTarget target,
  ) => _states.putIfAbsent(
    target.key,
    () => StreamController<DeviceOutputControlState>.broadcast(),
  );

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
