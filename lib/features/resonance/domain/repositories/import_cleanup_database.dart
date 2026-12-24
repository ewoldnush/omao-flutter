import '../models/import_cleanup_contract.dart';

/// Database-only capability. Results never authorize filesystem deletion.
abstract interface class ImportCleanupDatabase {
  /// Identity of the captured storage instance, not a filesystem path.
  Object get storageIdentity;
  Object get writeCoordinatorIdentity;

  /// Returns confirmed only after the transaction commit has returned.
  Future<ImportCleanupDatabaseResult> rollbackItem(
    ImportCleanupBinding binding,
  );

  /// Returns all relevant raw reference fields in one consistent snapshot,
  /// or unavailable without exposing partial results.
  Future<ImportReferenceSnapshot> readAllReferences();
}
