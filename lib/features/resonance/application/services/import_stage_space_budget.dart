import '../../domain/models/import_transaction_contract.dart';
import '../../domain/models/import_space_budget.dart';
import 'import_space_ledger.dart';

/// Binds the generic budget contract to one batch, stage and verified path per
/// volume. The ledger rechecks each path's identity when publishing a ticket.
class ImportStageSpaceBudget implements ImportSpaceBudget {
  ImportStageSpaceBudget({
    required this.ledger,
    required this.batchId,
    required this.stageId,
    required Map<String, String> directoryByVolume,
  }) : directoryByVolume = Map.unmodifiable(directoryByVolume);

  final ImportSpaceLedger ledger;
  final String batchId;
  final String stageId;
  final Map<String, String> directoryByVolume;

  @override
  Future<ImportStageSpaceReservation> reserve(
    Map<String, int> bytesByVolume,
  ) async {
    final bytes = <String, int>{};
    final expected = <String, String>{};
    for (final entry in bytesByVolume.entries) {
      final directory = directoryByVolume[entry.key];
      if (directory == null || expected.containsKey(directory)) {
        throw const ImportBudgetObservationUnavailable();
      }
      bytes[directory] = entry.value;
      expected[directory] = entry.key;
    }
    final ticket = await ledger.reserve(
      batchId: batchId,
      stageId: stageId,
      bytesByDirectory: bytes,
      expectedVolumesByDirectory: expected,
    );
    return ImportStageSpaceReservation(ticket);
  }
}

class ImportStageSpaceReservation implements ImportSpaceReservation {
  ImportStageSpaceReservation(this.ticket);

  final ImportSpaceTicket ticket;

  /// The caller must confirm that every writer has exited before releasing.
  @override
  Future<void> release() => ticket.releaseAfterWritersExit();
}
