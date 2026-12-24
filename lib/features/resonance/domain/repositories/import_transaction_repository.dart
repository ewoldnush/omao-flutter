import '../models/import_transaction_contract.dart';

/// Database-only operations. No method grants permission to delete a file.
abstract interface class ImportTransactionRepository {
  /// [beforeCommit] makes the synchronous cancellation/commit decision.
  /// A confirmed busy rollback can retry the whole transaction, so this
  /// callback may run more than once and must tolerate repeated calls.
  Future<List<ImportedDatabaseItem>> persistBatch(
    PreparedImportBatch batch, {
    required void Function() beforeCommit,
  });

  Future<ReleasedMediaReferences> deleteEntries(List<int> entryIds);

  Future<ReleasedMediaReferences> replaceResource({
    required int ownerId,
    required ImportResourceKind kind,
    required String newPath,
    String? language,
    String? subtitleFormat,
    bool collectionCover = false,
  });

  Future<List<MediaFileReference>> allFileReferences();

  /// Exact stored-path matches for reconciliation, not a deletion safety check.
  Future<Map<String, List<MediaFileReference>>> referencesForMediaPaths(
    List<String> paths,
  );

  Future<Map<String, List<ImportedDatabaseSnapshot>>> snapshotsForMediaPaths(
    List<String> paths,
  );
}
