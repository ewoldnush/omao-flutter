import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/import_space_ledger.dart';
import 'package:omao_app/features/resonance/application/services/import_stage_space_budget.dart';
import 'package:omao_app/features/resonance/domain/models/import_space_budget.dart';
import 'package:omao_app/features/resonance/domain/services/import_budget_arithmetic.dart';

class _Probe implements ImportVolumeProbe {
  final directories = <String, String>{};
  final volumes = <String, ImportVolumeObservation>{};

  @override
  Future<ImportVolumeObservation> observeDirectory(String directory) async =>
      volumes[directories[directory]]!;

  @override
  Future<Map<String, ImportVolumeObservation>> refresh(
    Set<String> keys,
  ) async => {
    for (final key in keys)
      if (volumes[key] != null) key: volumes[key]!,
  };
}

void main() {
  const mib = ImportBudgetArithmetic.mib;
  const max = ImportBudgetArithmetic.maxValue;

  test('resonance.import.budget.checked-arithmetic-rejects-overflow', () {
    expect(ImportBudgetArithmetic.ceilDiv(max, 20), 461168601842738791);
    expect(
      () => ImportBudgetArithmetic.add(max, 1),
      throwsA(isA<ImportBudgetArithmeticOverflow>()),
    );
    expect(
      () => ImportBudgetArithmetic.multiply(max, 2),
      throwsA(isA<ImportBudgetArithmeticOverflow>()),
    );
    expect(
      () => ImportBudgetArithmetic.alignMiB(max),
      throwsA(isA<ImportBudgetArithmeticOverflow>()),
    );
    expect(
      () => ImportBudgetArithmetic.unsignedLittleEndian(List.filled(8, 255)),
      throwsA(isA<ImportBudgetValueOutOfRange>()),
    );
    expect(ImportBudgetArithmetic.ceilRatioProduct([max, 2], [2]), max);
  });

  test('resonance.import.budget.shared-pool-reserves-atomically', () async {
    final probe =
        _Probe()
          ..directories.addAll({'/a': 'a', '/b': 'b'})
          ..volumes.addAll({
            'a': const ImportVolumeObservation(
              volumeKey: 'a',
              poolKey: 'p',
              availableBytes: 1000 * mib,
              poolAvailableBytes: 900 * mib,
            ),
            'b': const ImportVolumeObservation(
              volumeKey: 'b',
              poolKey: 'p',
              availableBytes: 1000 * mib,
              poolAvailableBytes: 900 * mib,
            ),
          });
    final ledger = ImportSpaceLedger(probe);
    await expectLater(
      ledger.reserve(
        batchId: '1',
        stageId: 'prepare',
        bytesByDirectory: {'/a': 200 * mib, '/b': 200 * mib},
      ),
      throwsA(isA<ImportInsufficientStorage>()),
    );
    final ticket = await ledger.reserve(
      batchId: '2',
      stageId: 'prepare',
      bytesByDirectory: {'/a': 400 * mib},
    );
    await ticket.releaseAfterWritersExit();
  });

  test('resonance.import.budget.same-volume-combines-headroom', () async {
    final probe =
        _Probe()
          ..directories.addAll({'/a': 'a', '/alias': 'a'})
          ..volumes['a'] = const ImportVolumeObservation(
            volumeKey: 'a',
            poolKey: 'a',
            availableBytes: 1056 * mib,
            poolAvailableBytes: 1056 * mib,
          );
    final ledger = ImportSpaceLedger(probe);
    final ticket = await ledger.reserve(
      batchId: '1',
      stageId: 'prepare',
      bytesByDirectory: {'/a': 500 * mib, '/alias': 300 * mib},
    );
    await ticket.recordWritten('a', 20 * mib, operationId: 'chunk-1');
    await ticket.recordWritten('a', 20 * mib, operationId: 'chunk-1');
    await expectLater(
      ticket.recordWritten(
        'a',
        20 * mib,
        operationId: 'chunk-2-conflict-over-limit',
      ),
      completes,
    );
    await ticket.releaseAfterWritersExit();
  });

  test('resonance.import.budget.changed-volume-fails-closed', () async {
    final probe =
        _Probe()
          ..directories['/a'] = 'a'
          ..volumes.addAll({
            'a': const ImportVolumeObservation(
              volumeKey: 'a',
              poolKey: 'p',
              availableBytes: 1000 * mib,
              poolAvailableBytes: 1000 * mib,
            ),
            'b': const ImportVolumeObservation(
              volumeKey: 'b',
              poolKey: 'p',
              availableBytes: 1000 * mib,
              poolAvailableBytes: 1000 * mib,
            ),
          });
    final ledger = ImportSpaceLedger(probe);
    final ticket = await ledger.reserve(
      batchId: '1',
      stageId: 'prepare',
      bytesByDirectory: {'/a': 100 * mib},
    );
    probe.directories['/a'] = 'b';
    await expectLater(
      ticket.revalidate(),
      throwsA(isA<ImportBudgetObservationUnavailable>()),
    );
    await ticket.releaseAfterWritersExit();
  });

  test('resonance.import.budget.ticket-adjustment-is-idempotent', () async {
    final probe =
        _Probe()
          ..directories['/a'] = 'a'
          ..volumes['a'] = const ImportVolumeObservation(
            volumeKey: 'a',
            poolKey: 'a',
            availableBytes: 800 * mib,
            poolAvailableBytes: 800 * mib,
          );
    final ledger = ImportSpaceLedger(probe);
    final ticket = await ledger.reserve(
      batchId: '1',
      stageId: 'prepare',
      bytesByDirectory: {'/a': 100 * mib},
    );
    await ticket.increaseRemaining({'a': 200 * mib}, operationId: 'expand');
    await ticket.increaseRemaining({'a': 200 * mib}, operationId: 'expand');
    await expectLater(
      ticket.increaseRemaining({'a': 300 * mib}, operationId: 'expand'),
      throwsA(isA<ImportBudgetTicketConflict>()),
    );
    await ticket.recordWritten('a', 300 * mib, operationId: 'written');
    await ticket.releaseAfterWritersExit();
  });

  test('resonance.import.budget.stage-adapter-verifies-volume', () async {
    final probe =
        _Probe()
          ..directories['/a'] = 'a'
          ..volumes['a'] = const ImportVolumeObservation(
            volumeKey: 'a',
            poolKey: 'a',
            availableBytes: 800 * mib,
            poolAvailableBytes: 800 * mib,
          );
    final ledger = ImportSpaceLedger(probe);
    final wrong = ImportStageSpaceBudget(
      ledger: ledger,
      batchId: '1',
      stageId: 'prepare',
      directoryByVolume: {'b': '/a'},
    );
    await expectLater(
      wrong.reserve({'b': 100 * mib}),
      throwsA(isA<ImportBudgetObservationUnavailable>()),
    );
    final correct = ImportStageSpaceBudget(
      ledger: ledger,
      batchId: '1',
      stageId: 'prepare',
      directoryByVolume: {'a': '/a'},
    );
    final reservation = await correct.reserve({'a': 100 * mib});
    await reservation.release();
  });

  test(
    'resonance.import.budget.concurrent-chunks-respect-reservation',
    () async {
      final probe =
          _Probe()
            ..directories['/a'] = 'a'
            ..volumes['a'] = const ImportVolumeObservation(
              volumeKey: 'a',
              poolKey: 'a',
              availableBytes: 800 * mib,
              poolAvailableBytes: 800 * mib,
            );
      final ticket = await ImportSpaceLedger(probe).reserve(
        batchId: '1',
        stageId: 'prepare',
        bytesByDirectory: {'/a': 100},
      );
      await ticket.claimChunk('a', 60, operationId: 'one');
      await expectLater(
        ticket.claimChunk('a', 50, operationId: 'two'),
        throwsA(isA<ImportChunkBudgetExceeded>()),
      );
      await ticket.claimChunk('a', 40, operationId: 'two');
      await ticket.recordWritten('a', 60, operationId: 'one');
      await ticket.recordWritten('a', 40, operationId: 'two');
      await ticket.releaseAfterWritersExit();
    },
  );

  test('resonance.import.budget.write-directory-verifies-volume', () async {
    final probe =
        _Probe()
          ..directories.addAll({'/a': 'a', '/b': 'b'})
          ..volumes.addAll({
            'a': const ImportVolumeObservation(
              volumeKey: 'a',
              poolKey: 'p',
              availableBytes: 800 * mib,
              poolAvailableBytes: 800 * mib,
            ),
            'b': const ImportVolumeObservation(
              volumeKey: 'b',
              poolKey: 'p',
              availableBytes: 800 * mib,
              poolAvailableBytes: 800 * mib,
            ),
          });
    final ticket = await ImportSpaceLedger(
      probe,
    ).reserve(batchId: '1', stageId: 'prepare', bytesByDirectory: {'/a': 100});
    await expectLater(
      ticket.claimChunk('a', 1, operationId: 'one', directory: '/b'),
      throwsA(isA<ImportBudgetObservationUnavailable>()),
    );
    await ticket.claimChunk('a', 1, operationId: 'one', directory: '/a');
    await ticket.recordWritten('a', 1, operationId: 'one');
    await ticket.releaseAfterWritersExit();
  });
}
