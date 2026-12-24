import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/anchored_import_directory.dart';
import 'package:omao_app/features/resonance/application/services/import_space_ledger.dart';
import 'package:omao_app/features/resonance/application/services/import_ticket_chunk_budget.dart';
import 'package:omao_app/features/resonance/domain/models/import_space_budget.dart';
import 'package:omao_app/features/resonance/domain/services/import_budget_arithmetic.dart';

class _Probe implements ImportVolumeProbe {
  int free = 300 * 1024 * 1024;
  @override
  Future<ImportVolumeObservation> observeDirectory(String directory) async =>
      ImportVolumeObservation(
        volumeKey: 'v',
        poolKey: 'p',
        availableBytes: free,
        poolAvailableBytes: free,
      );
  @override
  Future<Map<String, ImportVolumeObservation>> refresh(
    Set<String> volumeKeys,
  ) async => {for (final key in volumeKeys) key: await observeDirectory('')};
}

class _Handle
    implements AnchoredImportDirectoryHandle, AnchoredImportFileWriter {
  _Handle(this.probe);
  final _Probe probe;
  bool closed = false;
  bool cleaned = false;
  @override
  String get path => '/operation';
  @override
  Future<AnchoredImportFileWriter> createExclusive(String name) async => this;
  @override
  Future<void> write(List<int> bytes) async => probe.free = 1;
  @override
  Future<void> close() async => closed = true;
  @override
  Future<void> cleanupOwned() async {
    if (!closed) throw StateError('writer still active');
    cleaned = true;
    probe.free = 300 * 1024 * 1024;
  }
}

void main() {
  test('resonance.import.budget.cleanup-retries-real-ticket', () async {
    final probe = _Probe();
    final ticket = await ImportSpaceLedger(probe).reserve(
      batchId: 'batch',
      stageId: 'prepare',
      bytesByDirectory: {'/imports': 16},
    );
    final handle = _Handle(probe);
    final budget = ImportTicketChunkBudget(
      ticket: ticket,
      volumeKey: 'v',
      writerId: 'writer',
      directory: handle.path,
    );
    final directory = AnchoredImportDirectory(handle: handle, budget: budget);
    await expectLater(
      directory.copyFrom(Stream.value([1]), 'audio.mp3'),
      throwsA(isA<ImportInsufficientStorage>()),
    );
    expect(handle.closed, isTrue);
    await expectLater(
      ticket.releaseAfterWritersExit(),
      throwsA(isA<ImportBudgetLedgerInvalid>()),
    );
    await directory.cleanup();
    expect(handle.cleaned, isTrue);
    await ticket.releaseAfterWritersExit();
  });
}
