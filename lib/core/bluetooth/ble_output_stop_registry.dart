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

/// Core-side diagnostic reason for the first caller that starts a shared
/// exact-session stop operation. Later joiners never replace this value.
enum BleOutputStopReason {
  idleRequested,
  released,
  ownerPreempted,
  disconnectRequested,
  sessionInvalidated,
  productConflict,
  outputWriteFailed,
}

/// The exact-session safety-stop state retained by the BLE owner.
///
/// A failed stop deliberately stays locked until the physical session ends.
/// This prevents a rebuilt Device manager from treating an old, unsafe
/// session as a new clean output target.
enum BleOutputStopSessionStatus {
  ready,
  pending,
  safetyStopFailed,
  outputInvalidated,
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
  BleOutputStopRegistry({
    this.outcomeRetention = const Duration(minutes: 1),
    this.stopTimeout = const Duration(seconds: 10),
    Timer Function(Duration duration, void Function() callback)? timer,
    DateTime Function()? now,
  }) : _timer = timer ?? Timer.new,
       _now = now ?? DateTime.now;

  final Duration outcomeRetention;
  final Duration stopTimeout;
  final Timer Function(Duration duration, void Function() callback) _timer;
  final DateTime Function() _now;
  final Map<BleDeviceOutputTarget, _StopRecord> _records = {};
  final Map<BleOutputStopTicket, _StopRecord> _tickets = {};
  final Map<BleOutputStopOperation, _CompletedStop> _completed = {};
  final Set<BleDeviceOutputTarget> _failedTargets = {};
  final Set<BleDeviceOutputTarget> _invalidatedTargets = {};
  final Map<BleDeviceOutputTarget, StreamController<BleOutputStopSessionStatus>>
  _statusControllers = {};

  BleOutputStopSessionStatus statusOf(BleDeviceOutputTarget target) {
    if (_invalidatedTargets.contains(target)) {
      return BleOutputStopSessionStatus.outputInvalidated;
    }
    if (_records.containsKey(target)) return BleOutputStopSessionStatus.pending;
    if (_failedTargets.contains(target)) {
      return BleOutputStopSessionStatus.safetyStopFailed;
    }
    return BleOutputStopSessionStatus.ready;
  }

  Stream<BleOutputStopSessionStatus> watchStatus(
    BleDeviceOutputTarget target,
  ) async* {
    yield statusOf(target);
    yield* _statusController(target).stream;
  }

  BleOutputStopBeginResult beginStop(
    BleDeviceOutputTarget target, {
    required BleOutputStopReason reason,
  }) {
    _purgeExpired();
    final record = _records[target];
    if (record != null) return BleOutputStopAlreadyPending(record.operation);
    if (_failedTargets.contains(target)) {
      return const BleOutputStopImmediatelyFinished(
        BleOutputStopOutcome.safetyStopFailed,
      );
    }
    final next = _StopRecord(reason)..target = target;
    _records[target] = next;
    _tickets[next.ticket] = next;
    next.timeout = _timer(stopTimeout, () {
      if (identical(_records[target], next)) {
        _finish(target, next, BleOutputStopOutcome.safetyStopFailed);
      }
    });
    _publishStatus(target);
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

  /// Returns the immutable reason of a pending or retained completed
  /// operation. It is diagnostic-only and never affects a joining caller's
  /// own cleanup semantics.
  BleOutputStopReason? reasonOf(BleOutputStopOperation operation) {
    final completed = _completed[operation];
    if (completed != null) return completed.reason;
    for (final record in _records.values) {
      if (identical(record.operation, operation)) return record.reason;
    }
    return null;
  }

  void completeStop(
    BleOutputStopTicket ticket,
    BleOutputStopExecutionResult result,
  ) {
    final record = _tickets.remove(ticket);
    if (record == null) return;
    final target = record.target;
    if (target == null) return;
    _finish(target, record, _map(result));
  }

  void finalizeTerminatedSession(BleDeviceOutputTarget target) {
    final record = _records[target];
    if (record != null) {
      _finish(target, record, BleOutputStopOutcome.targetUnavailable);
    }
    _failedTargets.remove(target);
    _invalidatedTargets.remove(target);
    _publishStatus(target);
  }

  /// Makes this exact physical session permanently non-output-capable until
  /// [finalizeTerminatedSession] removes its Registry record.
  void markOutputInvalidated(BleDeviceOutputTarget target) {
    _invalidatedTargets.add(target);
    // The Router target is about to disappear, so an Adapter that still owns
    // this ticket can no longer prove a physical stop.  Do not leave callers
    // awaiting an Adapter callback until the whole connection is terminated.
    final record = _records[target];
    if (record != null) {
      _finish(target, record, BleOutputStopOutcome.targetUnavailable);
      return;
    }
    _publishStatus(target);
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

  void _finish(
    BleDeviceOutputTarget target,
    _StopRecord record,
    BleOutputStopOutcome outcome,
  ) {
    if (!identical(_records[target], record) &&
        !_tickets.containsKey(record.ticket)) {
      return;
    }
    record.timeout?.cancel();
    _records.remove(target);
    _tickets.remove(record.ticket);
    record.target = target;
    if (outcome == BleOutputStopOutcome.safetyStopFailed) {
      _failedTargets.add(target);
    }
    _completed[record.operation] = _CompletedStop(
      outcome,
      _now().add(outcomeRetention),
      record.reason,
    );
    if (!record.completer.isCompleted) record.completer.complete(outcome);
    _publishStatus(target);
  }

  StreamController<BleOutputStopSessionStatus> _statusController(
    BleDeviceOutputTarget target,
  ) => _statusControllers.putIfAbsent(
    target,
    () => StreamController<BleOutputStopSessionStatus>.broadcast(),
  );

  void _publishStatus(BleDeviceOutputTarget target) {
    final controller = _statusControllers[target];
    if (controller != null && !controller.isClosed) {
      controller.add(statusOf(target));
    }
  }

  void _purgeExpired() {
    final now = _now();
    _completed.removeWhere((_, value) => !value.expiresAt.isAfter(now));
  }
}

class _StopRecord {
  _StopRecord(this.reason);

  final BleOutputStopReason reason;
  final BleOutputStopOperation operation = BleOutputStopOperation._();
  final BleOutputStopTicket ticket = BleOutputStopTicket._();
  final Completer<BleOutputStopOutcome> completer =
      Completer<BleOutputStopOutcome>();
  BleDeviceOutputTarget? target;
  Timer? timeout;
}

class _CompletedStop {
  const _CompletedStop(this.outcome, this.expiresAt, this.reason);
  final BleOutputStopOutcome outcome;
  final DateTime expiresAt;
  final BleOutputStopReason reason;
}
