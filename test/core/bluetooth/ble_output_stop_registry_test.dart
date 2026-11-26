import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_output_stop_registry.dart';

void main() {
  const target = BleDeviceOutputTarget(
    logicalDeviceId: 'device',
    connectionSessionId: 7,
  );

  test('ble.output-stop-registry.shares-one-operation-and-outcome', () async {
    final registry = BleOutputStopRegistry();
    final first =
        registry.beginStop(target, reason: BleOutputStopReason.idleRequested)
            as BleOutputStopStarted;
    final second =
        registry.beginStop(target, reason: BleOutputStopReason.released)
            as BleOutputStopAlreadyPending;

    expect(identical(first.operation, second.operation), isTrue);
    expect(
      registry.reasonOf(first.operation),
      BleOutputStopReason.idleRequested,
    );
    final firstWaiter = registry.awaitOutcome(first.operation);
    final secondWaiter = registry.awaitOutcome(second.operation);
    registry.completeStop(first.ticket, BleOutputStopExecutionResult.stopped);

    expect(await firstWaiter, BleOutputStopOutcome.stopped);
    expect(await secondWaiter, BleOutputStopOutcome.stopped);
    expect(
      await registry.awaitOutcome(first.operation),
      BleOutputStopOutcome.stopped,
    );

    registry.completeStop(first.ticket, BleOutputStopExecutionResult.failed);
    expect(
      await registry.awaitOutcome(first.operation),
      BleOutputStopOutcome.stopped,
    );
  });

  test(
    'ble.output-stop-registry.termination-finalizes-pending-operation',
    () async {
      final registry = BleOutputStopRegistry();
      final begun =
          registry.beginStop(
                target,
                reason: BleOutputStopReason.sessionInvalidated,
              )
              as BleOutputStopStarted;
      final waiter = registry.awaitOutcome(begun.operation);

      registry.finalizeTerminatedSession(target);
      expect(await waiter, BleOutputStopOutcome.targetUnavailable);
      expect(
        await registry.awaitOutcome(begun.operation),
        BleOutputStopOutcome.targetUnavailable,
      );

      registry.completeStop(begun.ticket, BleOutputStopExecutionResult.stopped);
      expect(
        await registry.awaitOutcome(begun.operation),
        BleOutputStopOutcome.targetUnavailable,
      );
    },
  );

  test(
    'ble.output-stop-registry.output-invalidation-finalizes-pending-operation',
    () async {
      final registry = BleOutputStopRegistry();
      final begun =
          registry.beginStop(
                target,
                reason: BleOutputStopReason.sessionInvalidated,
              )
              as BleOutputStopStarted;

      registry.markOutputInvalidated(target);

      expect(
        await registry.awaitOutcome(begun.operation),
        BleOutputStopOutcome.targetUnavailable,
      );
      expect(
        registry.statusOf(target),
        BleOutputStopSessionStatus.outputInvalidated,
      );
      registry.completeStop(begun.ticket, BleOutputStopExecutionResult.stopped);
      expect(
        await registry.awaitOutcome(begun.operation),
        BleOutputStopOutcome.targetUnavailable,
      );
    },
  );

  test(
    'core.bluetooth.output-stop-registry.failure-lock-persists-until-session-termination',
    () async {
      final registry = BleOutputStopRegistry();
      final begun =
          registry.beginStop(target, reason: BleOutputStopReason.released)
              as BleOutputStopStarted;

      registry.completeStop(begun.ticket, BleOutputStopExecutionResult.failed);

      expect(
        registry.statusOf(target),
        BleOutputStopSessionStatus.safetyStopFailed,
      );
      expect(
        registry.beginStop(target, reason: BleOutputStopReason.ownerPreempted),
        isA<BleOutputStopImmediatelyFinished>().having(
          (result) => result.outcome,
          'outcome',
          BleOutputStopOutcome.safetyStopFailed,
        ),
      );

      registry.finalizeTerminatedSession(target);

      expect(registry.statusOf(target), BleOutputStopSessionStatus.ready);
      expect(
        registry.beginStop(target, reason: BleOutputStopReason.ownerPreempted),
        isA<BleOutputStopStarted>(),
      );
    },
  );

  test(
    'core.bluetooth.output-stop-registry.timeout-locks-and-retains-terminal-outcome',
    () async {
      final timers = <_ControllableTimer>[];
      final registry = BleOutputStopRegistry(
        stopTimeout: const Duration(seconds: 1),
        outcomeRetention: const Duration(minutes: 1),
        timer: (_, callback) {
          final timer = _ControllableTimer(callback);
          timers.add(timer);
          return timer;
        },
      );
      final begun =
          registry.beginStop(target, reason: BleOutputStopReason.ownerPreempted)
              as BleOutputStopStarted;
      final outcome = registry.awaitOutcome(begun.operation);

      timers.single.fire();

      expect(await outcome, BleOutputStopOutcome.safetyStopFailed);
      expect(
        registry.statusOf(target),
        BleOutputStopSessionStatus.safetyStopFailed,
      );
      expect(
        registry.reasonOf(begun.operation),
        BleOutputStopReason.ownerPreempted,
      );
    },
  );

  test(
    'core.bluetooth.output-stop-registry.expired-outcome-rejects-late-await',
    () async {
      var now = DateTime(2026);
      final registry = BleOutputStopRegistry(
        outcomeRetention: const Duration(seconds: 1),
        now: () => now,
      );
      final begun =
          registry.beginStop(target, reason: BleOutputStopReason.released)
              as BleOutputStopStarted;
      registry.completeStop(begun.ticket, BleOutputStopExecutionResult.stopped);
      now = now.add(const Duration(seconds: 1));

      await expectLater(
        registry.awaitOutcome(begun.operation),
        throwsA(isA<StateError>()),
      );
    },
  );
}

class _ControllableTimer implements Timer {
  _ControllableTimer(this._callback);

  final void Function() _callback;
  var _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() => _active = false;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }
}
