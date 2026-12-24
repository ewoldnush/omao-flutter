import 'dart:async';

import '../../domain/models/import_space_budget.dart';
import '../../domain/services/import_budget_arithmetic.dart';

typedef _Math = ImportBudgetArithmetic;

/// Process-local coordinator. Share one instance across all import writers.
class ImportSpaceLedger {
  ImportSpaceLedger(this._probe);

  final ImportVolumeProbe _probe;
  final Map<(String, String), _Ticket> _tickets = {};
  final Set<(String, String)> _closed = {};
  Future<void> _tail = Future.value();

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        result.complete(await action());
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  /// Directories on the same budget volume are merged before headroom.
  /// Repeating the same batch/stage and plan returns its existing ticket.
  Future<ImportSpaceTicket> reserve({
    required String batchId,
    required String stageId,
    required Map<String, int> bytesByDirectory,
    Map<String, String> expectedVolumesByDirectory = const {},
  }) => _serial(() async {
    if (batchId.isEmpty || stageId.isEmpty) {
      throw const ImportBudgetTicketConflict();
    }
    final id = (batchId, stageId);
    if (_closed.contains(id)) throw const ImportBudgetTicketConflict();
    final plan = Map<String, int>.unmodifiable(bytesByDirectory);
    final existing = _tickets[id];
    if (existing != null) {
      if (!_samePlan(existing.plan, plan)) {
        throw const ImportBudgetTicketConflict();
      }
      for (final entry in expectedVolumesByDirectory.entries) {
        if ((plan[entry.key] ?? 0) > 0 &&
            existing.directories[entry.key] != entry.value) {
          throw const ImportBudgetObservationUnavailable();
        }
      }
      await _check(_tickets);
      return ImportSpaceTicket._(this, id);
    }

    final amounts = <String, int>{};
    final pools = <String, String>{};
    final directories = <String, String>{};
    for (final entry in plan.entries) {
      _Math.value(BigInt.from(entry.value));
      if (entry.value == 0) continue;
      final observation = await _probe.observeDirectory(entry.key);
      _validateObservation(observation);
      final expected = expectedVolumesByDirectory[entry.key];
      if (expected != null && expected != observation.volumeKey) {
        throw const ImportBudgetObservationUnavailable();
      }
      final previousPool = pools[observation.volumeKey];
      if (previousPool != null && previousPool != observation.poolKey) {
        throw const ImportBudgetObservationUnavailable();
      }
      pools[observation.volumeKey] = observation.poolKey;
      directories[entry.key] = observation.volumeKey;
      amounts[observation.volumeKey] = _add(
        amounts[observation.volumeKey] ?? 0,
        entry.value,
        stageId,
        observation.volumeKey,
      );
    }
    final ticket = _Ticket(plan, amounts, pools, directories, {}, {}, {
      for (final entry in amounts.entries)
        entry.key: _Math.headroom(entry.value),
    }, {});
    final candidate = {..._tickets, id: ticket};
    await _check(candidate);
    _tickets[id] = ticket;
    return ImportSpaceTicket._(this, id);
  });

  Future<void> _consume(
    (String, String) id,
    String volume,
    int bytes,
    String operationId,
  ) => _serial(() async {
    final ticket = _tickets[id];
    if (ticket == null || !ticket.remaining.containsKey(volume)) {
      throw const ImportBudgetLedgerInvalid();
    }
    if (operationId.isEmpty) throw const ImportBudgetTicketConflict();
    final prior = ticket.operations[operationId];
    if (prior != null) {
      if (prior != (volume, bytes)) throw const ImportBudgetTicketConflict();
      return;
    }
    final pending = ticket.pending[operationId];
    if (pending != null && pending != (volume, bytes)) {
      throw const ImportBudgetTicketConflict();
    }
    final otherPending = _Math.sum(
      ticket.pending.entries
          .where(
            (entry) => entry.key != operationId && entry.value.$1 == volume,
          )
          .map((entry) => entry.value.$2),
    );
    final usable = _Math.subtract(ticket.remaining[volume]!, otherPending);
    _Math.subtract(usable, bytes);
    final remaining = Map<String, int>.of(ticket.remaining);
    remaining[volume] = _Math.subtract(remaining[volume]!, bytes);
    final updated = _Ticket(
      ticket.plan,
      remaining,
      ticket.pools,
      ticket.directories,
      {...ticket.operations, operationId: (volume, bytes)},
      ticket.adjustments,
      ticket.headroom,
      Map.of(ticket.pending)..remove(operationId),
    );
    final candidate = {..._tickets, id: updated};
    // Do not release any reservation until refreshed capacity is verified.
    await _check(candidate);
    _tickets[id] = updated;
  });

  Future<void> _increase(
    (String, String) id,
    Map<String, int> additions,
    String operationId,
  ) => _serial(() async {
    final ticket = _tickets[id];
    if (ticket == null) throw const ImportBudgetLedgerInvalid();
    if (operationId.isEmpty) throw const ImportBudgetTicketConflict();
    final previous = ticket.adjustments[operationId];
    if (previous != null) {
      if (!_samePlan(previous, additions)) {
        throw const ImportBudgetTicketConflict();
      }
      return;
    }
    final remaining = Map<String, int>.of(ticket.remaining);
    final headroom = Map<String, int>.of(ticket.headroom);
    for (final addition in additions.entries) {
      if (!remaining.containsKey(addition.key)) {
        throw const ImportBudgetLedgerInvalid();
      }
      final amount = _add(
        remaining[addition.key]!,
        addition.value,
        id.$2,
        addition.key,
      );
      remaining[addition.key] = amount;
      final neededHeadroom = _Math.headroom(amount);
      if (neededHeadroom > headroom[addition.key]!) {
        headroom[addition.key] = neededHeadroom;
      }
    }
    final updated = _Ticket(
      ticket.plan,
      remaining,
      ticket.pools,
      ticket.directories,
      ticket.operations,
      {...ticket.adjustments, operationId: Map.unmodifiable(additions)},
      headroom,
      ticket.pending,
    );
    await _check({..._tickets, id: updated});
    _tickets[id] = updated;
  });

  Future<void> _release((String, String) id) => _serial(() async {
    if (_closed.contains(id)) return;
    if (_tickets[id]?.pending.isNotEmpty ?? false) {
      throw const ImportBudgetLedgerInvalid();
    }
    if (_tickets.remove(id) == null) throw const ImportBudgetLedgerInvalid();
    _closed.add(id);
  });

  Future<void> _claimChunk(
    (String, String) id,
    String volume,
    int bytes,
    String operationId,
    String? directory,
  ) => _serial(() async {
    final ticket = _tickets[id];
    if (ticket == null ||
        !ticket.remaining.containsKey(volume) ||
        operationId.isEmpty ||
        ticket.pending.containsKey(operationId) ||
        ticket.operations.containsKey(operationId)) {
      throw const ImportBudgetTicketConflict();
    }
    final outstanding = _Math.sum(
      ticket.pending.values
          .where((value) => value.$1 == volume)
          .map((value) => value.$2),
    );
    final available = _Math.subtract(ticket.remaining[volume]!, outstanding);
    _Math.value(BigInt.from(bytes));
    if (bytes > available) throw const ImportChunkBudgetExceeded();
    if (directory != null) {
      final actual = await _probe.observeDirectory(directory);
      _validateObservation(actual);
      if (actual.volumeKey != volume ||
          actual.poolKey != ticket.pools[volume]) {
        throw const ImportBudgetObservationUnavailable();
      }
    }
    await _check(_tickets);
    _tickets[id] = _Ticket(
      ticket.plan,
      ticket.remaining,
      ticket.pools,
      ticket.directories,
      ticket.operations,
      ticket.adjustments,
      ticket.headroom,
      {...ticket.pending, operationId: (volume, bytes)},
    );
  });

  Future<void> _abandonChunk(
    (String, String) id,
    String operationId,
  ) => _serial(() async {
    final ticket = _tickets[id];
    if (ticket == null) throw const ImportBudgetLedgerInvalid();
    if (!ticket.pending.containsKey(operationId)) return;
    // Keep the full unwritten budget reserved globally; only the claim inside
    // this ticket is released after all writes have stopped and capacity refreshes.
    await _check(_tickets);
    _tickets[id] = _Ticket(
      ticket.plan,
      ticket.remaining,
      ticket.pools,
      ticket.directories,
      ticket.operations,
      ticket.adjustments,
      ticket.headroom,
      Map.of(ticket.pending)..remove(operationId),
    );
  });

  Future<void> _check(Map<(String, String), _Ticket> tickets) async {
    final volumeTotals = <String, int>{};
    final poolTotals = <String, int>{};
    final pools = <String, String>{};
    for (final ticketEntry in tickets.entries) {
      final ticket = ticketEntry.value;
      for (final directory in ticket.directories.entries) {
        final current = await _probe.observeDirectory(directory.key);
        _validateObservation(current);
        if (current.volumeKey != directory.value ||
            current.poolKey != ticket.pools[directory.value]) {
          throw const ImportBudgetObservationUnavailable();
        }
      }
      for (final entry in ticket.remaining.entries) {
        final volume = entry.key;
        final pool = ticket.pools[volume]!;
        if (pools.containsKey(volume) && pools[volume] != pool) {
          throw const ImportBudgetObservationUnavailable();
        }
        pools[volume] = pool;
        final need = _add(
          entry.value,
          ticket.headroom[volume]!,
          ticketEntry.key.$2,
          volume,
        );
        volumeTotals[volume] = _add(
          volumeTotals[volume] ?? 0,
          need,
          ticketEntry.key.$2,
          volume,
        );
        poolTotals[pool] = _add(
          poolTotals[pool] ?? 0,
          need,
          ticketEntry.key.$2,
          volume,
        );
      }
    }
    if (volumeTotals.isEmpty) return;
    final observations = await _probe.refresh(volumeTotals.keys.toSet());
    final poolFree = <String, int>{};
    for (final volume in volumeTotals.keys) {
      final observation = observations[volume];
      if (observation == null ||
          observation.volumeKey != volume ||
          observation.poolKey != pools[volume]) {
        throw const ImportBudgetObservationUnavailable();
      }
      _validateObservation(observation);
      final previous = poolFree[observation.poolKey];
      if (previous == null || observation.poolAvailableBytes < previous) {
        poolFree[observation.poolKey] = observation.poolAvailableBytes;
      }
    }
    for (final entry in volumeTotals.entries) {
      if (entry.value > observations[entry.key]!.availableBytes) {
        throw ImportInsufficientStorage(entry.key);
      }
    }
    for (final entry in poolTotals.entries) {
      if (entry.value > poolFree[entry.key]!) {
        throw ImportInsufficientStorage(entry.key);
      }
    }
  }

  static void _validateObservation(ImportVolumeObservation observation) {
    if (observation.volumeKey.isEmpty || observation.poolKey.isEmpty) {
      throw const ImportBudgetObservationUnavailable();
    }
    _Math.value(BigInt.from(observation.availableBytes));
    _Math.value(BigInt.from(observation.poolAvailableBytes));
  }

  static int _add(int a, int b, String stage, String volume) {
    try {
      return _Math.add(a, b);
    } on ImportBudgetArithmeticOverflow catch (error) {
      throw error.withContext(stage: stage, volumeKey: volume);
    }
  }

  static bool _samePlan(Map<String, int> a, Map<String, int> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}

class _Ticket {
  _Ticket(
    this.plan,
    this.remaining,
    this.pools,
    this.directories,
    this.operations,
    this.adjustments,
    this.headroom,
    this.pending,
  );
  final Map<String, int> plan;
  final Map<String, int> remaining;
  final Map<String, String> pools;
  final Map<String, String> directories;
  final Map<String, (String, int)> operations;
  final Map<String, Map<String, int>> adjustments;
  final Map<String, int> headroom;
  final Map<String, (String, int)> pending;
}

class ImportSpaceTicket {
  ImportSpaceTicket._(this._ledger, this._id);
  final ImportSpaceLedger _ledger;
  final (String, String) _id;

  /// Call after bytes have reached disk; capacity is refreshed before release.
  Future<void> recordWritten(
    String volumeKey,
    int bytes, {
    required String operationId,
  }) => _ledger._consume(_id, volumeKey, bytes, operationId);

  Future<void> claimChunk(
    String volumeKey,
    int bytes, {
    required String operationId,
    String? directory,
  }) => _ledger._claimChunk(_id, volumeKey, bytes, operationId, directory);

  /// Caller confirms the write has exited; global stage reservation remains.
  Future<void> abandonChunkAfterWriterExit(String operationId) =>
      _ledger._abandonChunk(_id, operationId);

  /// Atomically increases existing volume reservations before starting work.
  Future<void> increaseRemaining(
    Map<String, int> bytesByVolume, {
    required String operationId,
  }) => _ledger._increase(_id, bytesByVolume, operationId);

  /// Recheck directory identity and all active reservations before writing.
  Future<void> revalidate() => _ledger._serial(() async {
    if (!_ledger._tickets.containsKey(_id)) {
      throw const ImportBudgetLedgerInvalid();
    }
    await _ledger._check(_ledger._tickets);
  });

  /// Caller must first confirm all writers using this ticket have exited.
  Future<void> releaseAfterWritersExit() => _ledger._release(_id);
}
