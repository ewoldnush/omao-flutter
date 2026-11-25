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
    final first = registry.beginStop(target) as BleOutputStopStarted;
    final second = registry.beginStop(target) as BleOutputStopAlreadyPending;

    expect(identical(first.operation, second.operation), isTrue);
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
      final begun = registry.beginStop(target) as BleOutputStopStarted;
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
}
