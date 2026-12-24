import 'audio_entry.dart';
import 'subtitle.dart';

/// Identifies an immutable ZIP selection independently of its display name.
class ZipMemberIdentity {
  const ZipMemberIdentity(this.snapshotId, this.ordinal);

  final String snapshotId;
  final int ordinal;

  @override
  bool operator ==(Object other) =>
      other is ZipMemberIdentity &&
      other.snapshotId == snapshotId &&
      other.ordinal == ordinal;

  @override
  int get hashCode => Object.hash(snapshotId, ordinal);
}

enum ImportResourceKind { cover, subtitle, script, signal }

enum ImportArtifactKind { media, cover, subtitle, script, signal }

class ImportStorageScope {
  const ImportStorageScope({
    required this.userRoot,
    required this.storageEpoch,
  });

  final String userRoot;
  final int storageEpoch;
}

class ImportPreparationFailure {
  const ImportPreparationFailure({required this.itemId, required this.message});

  final String itemId;
  final String message;
}

class ImportPreparationResult {
  ImportPreparationResult({
    required this.batch,
    required List<ImportPreparationFailure> failures,
  }) : failures = List.unmodifiable(failures);

  final PreparedImportBatch batch;
  final List<ImportPreparationFailure> failures;
}

enum ResourceDeletionStatus {
  deleted,
  resourceBusy,
  filesPending,
  playbackFailed,
  outcomeUnknown,
}

class ResourceDeletionResult {
  ResourceDeletionResult({
    required this.status,
    List<int> busyEntryIds = const [],
  }) : busyEntryIds = List.unmodifiable(busyEntryIds);

  final ResourceDeletionStatus status;
  final List<int> busyEntryIds;
}

class PreparedImportResource {
  const PreparedImportResource({
    required this.kind,
    required this.filePath,
    this.language,
    this.subtitleFormat,
  });

  final ImportResourceKind kind;
  final String filePath;
  final String? language;
  final SubtitleFormat? subtitleFormat;
}

class ImportResourceWarning {
  const ImportResourceWarning({
    required this.itemId,
    required this.kind,
    required this.message,
  });

  final String itemId;
  final ImportResourceKind kind;
  final String message;
}

/// Paths identify prepared files; this model does not grant file ownership.
class PreparedImportItem {
  PreparedImportItem({
    required this.itemId,
    required this.entry,
    required List<PreparedImportResource> resources,
  }) : resources = List.unmodifiable(resources);

  final String itemId;
  final AudioEntry entry;
  final List<PreparedImportResource> resources;
}

class PreparedImportBatch {
  PreparedImportBatch({
    required this.batchId,
    required this.storageEpoch,
    required List<PreparedImportItem> items,
    List<ImportResourceWarning> warnings = const [],
  }) : items = List.unmodifiable(items),
       warnings = List.unmodifiable(warnings);

  final String batchId;
  final int storageEpoch;
  final List<PreparedImportItem> items;
  final List<ImportResourceWarning> warnings;
}

enum ImportBatchPhase {
  preparing,
  persisting,
  commitInFlight,
  committed,
  cancelling,
  rolledBack,
  outcomeUnknown,
}

enum ImportTransactionFailureKind {
  cancelled,
  retryAfterRollback,
  aborted,
  outcomeUnknown,
}

class ImportTransactionCancelled implements Exception {
  const ImportTransactionCancelled();
}

/// A database error retains its cause and must not be interpreted as proof
/// that a transaction rolled back unless [kind] explicitly says so.
class ImportTransactionFailure implements Exception {
  const ImportTransactionFailure({
    required this.kind,
    required this.cause,
    required this.stackTrace,
  });

  final ImportTransactionFailureKind kind;
  final Object cause;
  final StackTrace stackTrace;
}

/// The implementation owns the synchronous cancel/commit decision.
abstract interface class ImportBatchLifecycle {
  ImportBatchPhase get phase;
  bool requestCancellation();
  void beginCommit();
}

class ImportedDatabaseItem {
  const ImportedDatabaseItem({required this.itemId, required this.entryId});

  final String itemId;
  final int entryId;
}

/// Database-only snapshot for reconciling a unique prepared media path.
class ImportedDatabaseSnapshot {
  ImportedDatabaseSnapshot({
    required this.entry,
    required List<PreparedImportResource> resources,
  }) : resources = List.unmodifiable(resources);

  final AudioEntry entry;
  final List<PreparedImportResource> resources;
}

/// A raw database field, preserved for conservative path resolution.
class MediaFileReference {
  const MediaFileReference({
    required this.table,
    required this.recordId,
    required this.field,
    required this.storedPath,
  });

  final String table;
  final int recordId;
  final String field;
  final String storedPath;
}

class ReleasedMediaReferences {
  ReleasedMediaReferences(List<MediaFileReference> references)
    : references = List.unmodifiable(references);

  final List<MediaFileReference> references;
}

/// Contract for future resource allocation; implementations own the handle.
abstract interface class ImportArtifactAllocator {
  Future<ImportArtifactHandle> allocate(String itemId, ImportArtifactKind kind);
}

abstract interface class ImportArtifactHandle {
  String get path;
  Future<void> discard();
}

abstract interface class ImportResourceTaskLease {
  bool get isValid;
  Future<void> release();
}

abstract interface class ImportSpaceReservation {
  Future<void> release();
}

abstract interface class ImportSpaceBudget {
  Future<ImportSpaceReservation> reserve(Map<String, int> bytesByVolume);
}

abstract interface class ImportResourceTasks {
  Future<ImportResourceTaskLease> acquire({
    required String userRoot,
    required int storageEpoch,
    required String operationId,
  });
}
