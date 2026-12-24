import 'anchored_import_directory.dart';
import 'import_space_ledger.dart';
import '../../domain/services/import_budget_arithmetic.dart';

/// One instance belongs to one writer and uses unique per-chunk operation IDs.
class ImportTicketChunkBudget
    implements ImportChunkBudget, AbortableImportChunkBudget {
  ImportTicketChunkBudget({
    required this.ticket,
    required this.volumeKey,
    required this.writerId,
    required this.directory,
  }) {
    if (writerId.isEmpty) throw ArgumentError.value(writerId, 'writerId');
  }

  final ImportSpaceTicket ticket;
  final String volumeKey;
  final String writerId;
  final String directory;
  int _sequence = 0;
  String? _pending;
  int? _pendingBytes;

  @override
  Future<void> beforeWrite(int bytes) async {
    if (_pending != null) throw StateError('A chunk is already in progress');
    final id = '$writerId:$_sequence';
    _sequence = ImportBudgetArithmetic.add(_sequence, 1);
    await ticket.claimChunk(
      volumeKey,
      bytes,
      operationId: id,
      directory: directory,
    );
    _pending = id;
    _pendingBytes = bytes;
  }

  @override
  Future<void> afterWrite(int bytes) async {
    final id = _pending;
    if (id == null || _pendingBytes != bytes) {
      throw StateError('Unexpected chunk completion');
    }
    await ticket.recordWritten(volumeKey, bytes, operationId: id);
    _pending = null;
    _pendingBytes = null;
  }

  @override
  Future<void> abandonPendingAfterWriterExit() async {
    final id = _pending;
    if (id == null) return;
    await ticket.abandonChunkAfterWriterExit(id);
    _pending = null;
    _pendingBytes = null;
  }
}
