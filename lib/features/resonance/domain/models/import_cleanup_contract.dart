import 'import_transaction_contract.dart';

/// A captured association from this import, not permission to delete a file.
class ImportCleanupBinding {
  const ImportCleanupBinding({
    required this.entryId,
    required this.mediaPath,
    this.confirmedAbsentBinding = false,
  });

  final int entryId;
  final String mediaPath;

  /// Set only when the caller has independently confirmed both the original
  /// entry binding and that the entry is absent. The transaction still checks
  /// the entry and all children/associations before reporting confirmation.
  final bool confirmedAbsentBinding;
}

enum ImportCleanupDatabaseStatus {
  rollbackConfirmed,
  notConfirmed,
  outcomeUnknown,
}

class ImportCleanupDatabaseResult {
  const ImportCleanupDatabaseResult({
    required this.status,
    this.cause,
    this.stackTrace,
  });

  final ImportCleanupDatabaseStatus status;
  final Object? cause;
  final StackTrace? stackTrace;
}

enum ImportReferenceSnapshotStatus { complete, unavailable }

/// Raw database fields only. A complete snapshot is not a deletion permit.
class ImportReferenceSnapshot {
  ImportReferenceSnapshot.complete(List<MediaFileReference> references)
    : status = ImportReferenceSnapshotStatus.complete,
      references = List.unmodifiable(references),
      cause = null,
      stackTrace = null;

  const ImportReferenceSnapshot.unavailable(this.cause, this.stackTrace)
    : status = ImportReferenceSnapshotStatus.unavailable,
      references = const [];

  final ImportReferenceSnapshotStatus status;
  final List<MediaFileReference> references;
  final Object? cause;
  final StackTrace? stackTrace;
}
