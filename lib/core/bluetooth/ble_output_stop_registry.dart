import 'dart:async';

import 'ble_device_output_router.dart';

/// One opaque operation for stopping output on an exact BLE session.
final class BleOutputStopOperation {
  BleOutputStopOperation._();
}

/// Capability to complete exactly one stop operation.
final class BleOutputStopTicket {
  BleOutputStopTicket._();
}

enum BleOutputStopExecutionResult {
  stopped,
  targetUnavailable,
  failed,
  timedOut,
}

enum BleOutputStopOutcome {
  stopped,
  alreadyInactive,
  targetUnavailable,
  safetyStopFailed,
}

sealed class BleOutputStopBeginResult {
  const BleOutputStopBeginResult();
}

final class BleOutputStopStarted extends BleOutputStopBeginResult {
  const BleOutputStopStarted(this.operation, this.ticket);
  final BleOutputStopOperation operation;
  final BleOutputStopTicket ticket;
}

final class BleOutputStopAlreadyPending extends BleOutputStopBeginResult {
  const BleOutputStopAlreadyPending(this.operation);
  final BleOutputStopOperation operation;
}

final class BleOutputStopImmediatelyFinished extends BleOutputStopBeginResult {
  const BleOutputStopImmediatelyFinished(this.outcome);
  final BleOutputStopOutcome outcome;
}

/// Registry-owned stop outcome store keyed by an exact BLE output target.
///
/// It has no Feature, owner or grant knowledge. Calls are synchronous until a
/// Future is returned, so begin/complete/finalize form a linearizable boundary.
final class BleOutputStopRegistry {
  BleOutputStopRegistry({this.outcomeRetention = const Duration(minutes: 1)});

  final Duration outcomeRetention;
  final Map<BleDeviceOutputTarget, _StopRecord> _records = {};
  final Map<BleOutputStopTicket, _StopRecord> _tickets = {};
  final Map<BleOutputStopOperation, _CompletedStop> _completed = {};

  BleOutputStopBeginResult beginStop(BleDeviceOutputTarget target) {
    _purgeExpired();
    final record = _records[target];
    if (record != null) return BleOutputStopAlreadyPending(record.operation);
    final next = _StopRecord();
    _records[target] = next;
    _tickets[next.ticket] = next;
    return BleOutputStopStarted(next.operation, next.ticket);
  }

  Future<BleOutputStopOutcome> awaitOutcome(BleOutputStopOperation operation) {
    _purgeExpired();
    final completed = _completed[operation];
    if (completed != null) return Future.value(completed.outcome);
    for (final record in _records.values) {
      if (identical(record.operation, operation)) {
        return record.completer.future;
      }
    }
    return Future.error(StateError('unknown stop operation'));
  }

  void completeStop(
    BleOutputStopTicket ticket,
    BleOutputStopExecutionResult result,
  ) {
    final record = _tickets.remove(ticket);
    if (record == null) return;
    BleDeviceOutputTarget? target;
    for (final entry in _records.entries) {
      if (identical(entry.value, record)) {
        target = entry.key;
        break;
      }
    }
    if (target == null) return;
    _records.remove(target);
    _finish(record, _map(result));
  }

  void finalizeTerminatedSession(BleDeviceOutputTarget target) {
    final record = _records.remove(target);
    if (record == null) return;
    _tickets.remove(record.ticket);
    _finish(record, BleOutputStopOutcome.targetUnavailable);
  }

  BleOutputStopOutcome _map(BleOutputStopExecutionResult result) =>
      switch (result) {
        BleOutputStopExecutionResult.stopped => BleOutputStopOutcome.stopped,
        BleOutputStopExecutionResult.targetUnavailable =>
          BleOutputStopOutcome.targetUnavailable,
        BleOutputStopExecutionResult.failed ||
        BleOutputStopExecutionResult
            .timedOut => BleOutputStopOutcome.safetyStopFailed,
      };

  void _finish(_StopRecord record, BleOutputStopOutcome outcome) {
    _completed[record.operation] = _CompletedStop(
      outcome,
      DateTime.now().add(outcomeRetention),
    );
    if (!record.completer.isCompleted) record.completer.complete(outcome);
  }

  void _purgeExpired() {
    final now = DateTime.now();
    _completed.removeWhere((_, value) => !value.expiresAt.isAfter(now));
  }
}

class _StopRecord {
  final BleOutputStopOperation operation = BleOutputStopOperation._();
  final BleOutputStopTicket ticket = BleOutputStopTicket._();
  final Completer<BleOutputStopOutcome> completer =
      Completer<BleOutputStopOutcome>();
}

class _CompletedStop {
  const _CompletedStop(this.outcome, this.expiresAt);
  final BleOutputStopOutcome outcome;
  final DateTime expiresAt;
}
