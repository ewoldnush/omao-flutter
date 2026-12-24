import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../core/database/daos/resonance_dao.dart';
import '../../../core/storage/media_path_resolver.dart';
import '../../../core/storage/user_database_write_coordinator.dart';
import '../../../core/storage/user_storage_service.dart';
import '../domain/models/import_cleanup_contract.dart';
import '../domain/repositories/import_cleanup_database.dart';
import 'import_transaction_repository_impl.dart';

/// Construct with the DAO, path resolver and coordinator captured from the
/// same storage instance. This adapter performs no filesystem operations.
class ImportCleanupDatabaseImpl implements ImportCleanupDatabase {
  ImportCleanupDatabaseImpl({
    required ResonanceDao dao,
    required MediaPathResolver paths,
    required UserDatabaseWriteCoordinator writes,
    Object? storageIdentity,
  }) : _dao = dao,
       _paths = paths,
       _writes = writes,
       storageIdentity = storageIdentity ?? dao,
       _references = ImportTransactionRepositoryImpl(dao, paths, writes);

  /// Capture all dependencies from one opened user-storage instance.
  factory ImportCleanupDatabaseImpl.fromStorage(UserStorageService storage) =>
      ImportCleanupDatabaseImpl(
        dao: storage.db.resonanceDao,
        paths: MediaPathResolver(
          importDirectory: storage.importDirectory,
          userRoot: storage.userRoot,
          avatarDirectory: storage.avatarDirectory,
        ),
        writes: storage.writeCoordinator,
        storageIdentity: storage,
      );

  final ResonanceDao _dao;
  final MediaPathResolver _paths;
  final UserDatabaseWriteCoordinator _writes;
  final ImportTransactionRepositoryImpl _references;
  @override
  final Object storageIdentity;
  @override
  Object get writeCoordinatorIdentity => _writes;

  @override
  Future<ImportCleanupDatabaseResult> rollbackItem(
    ImportCleanupBinding binding,
  ) async {
    final path = binding.mediaPath;
    final root = p.normalize(_paths.importDirectory);
    if (binding.entryId <= 0 ||
        !p.isAbsolute(path) ||
        path.contains('\u0000') ||
        p.split(path).contains('..') ||
        !p.isWithin(root, p.normalize(path))) {
      return ImportCleanupDatabaseResult(
        status: ImportCleanupDatabaseStatus.notConfirmed,
        cause: ArgumentError('Invalid captured import binding'),
      );
    }
    final absolute = p.normalize(path);
    final stored = _paths.toStoredPath(absolute);
    try {
      return await _writes.run('resonance.import.cleanup-item', () async {
        Object? bodyError;
        try {
          return await _dao.transaction(() async {
            try {
              final row = await _dao.getEntry(binding.entryId);
              if (row == null && !binding.confirmedAbsentBinding) {
                return const ImportCleanupDatabaseResult(
                  status: ImportCleanupDatabaseStatus.outcomeUnknown,
                  cause:
                      'Entry is absent and its captured binding is unconfirmed',
                );
              }
              if (row != null &&
                  row.filePath != stored &&
                  !(p.isAbsolute(row.filePath) &&
                      p.normalize(row.filePath) == absolute)) {
                return const ImportCleanupDatabaseResult(
                  status: ImportCleanupDatabaseStatus.outcomeUnknown,
                  cause: 'Entry binding differs from the captured media path',
                );
              }

              await _dao.deleteEntriesCompletely([binding.entryId]);
              if (!await _itemIsAbsent(binding.entryId)) {
                throw StateError('Entry or associated records remain');
              }
              return const ImportCleanupDatabaseResult(
                status: ImportCleanupDatabaseStatus.rollbackConfirmed,
              );
            } catch (error) {
              bodyError = error;
              rethrow;
            }
          });
        } catch (error, stackTrace) {
          if (identical(error, bodyError)) {
            if (error is SqliteException &&
                (error.resultCode == SqlError.SQLITE_BUSY ||
                    error.resultCode == SqlError.SQLITE_LOCKED)) {
              // The transaction body failed and Drift confirmed its rollback;
              // let the existing coordinator retry the whole operation.
              rethrow;
            }
            return ImportCleanupDatabaseResult(
              status: ImportCleanupDatabaseStatus.notConfirmed,
              cause: error,
              stackTrace: stackTrace,
            );
          }
          // Begin, rollback and commit failures can leave the result unknown.
          return ImportCleanupDatabaseResult(
            status: ImportCleanupDatabaseStatus.outcomeUnknown,
            cause: error,
            stackTrace: stackTrace,
          );
        }
      });
    } on UserDatabaseWriteLeaseExpiredException catch (error, stackTrace) {
      return ImportCleanupDatabaseResult(
        status: ImportCleanupDatabaseStatus.notConfirmed,
        cause: error,
        stackTrace: stackTrace,
      );
    } on UserDatabaseWriteRetryExhaustedException catch (error, stackTrace) {
      return ImportCleanupDatabaseResult(
        status: ImportCleanupDatabaseStatus.notConfirmed,
        cause: error,
        stackTrace: stackTrace,
      );
    } catch (error, stackTrace) {
      return ImportCleanupDatabaseResult(
        status: ImportCleanupDatabaseStatus.outcomeUnknown,
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<bool> _itemIsAbsent(int entryId) async {
    if (await _dao.getEntry(entryId) != null) return false;
    if ((await _dao.getSubtitlesForEntry(entryId)).isNotEmpty) return false;
    if ((await _dao.getSignalFilesForEntries([entryId])).isNotEmpty) {
      return false;
    }
    if ((await _dao.getScriptFilesForEntries([entryId])).isNotEmpty) {
      return false;
    }
    if ((await _dao.getCollectionIdsForEntry(entryId)).isNotEmpty) return false;
    final playlistRows =
        await (_dao.select(_dao.playlistItems)
          ..where((row) => row.entryId.equals(entryId))).get();
    return playlistRows.isEmpty;
  }

  @override
  Future<ImportReferenceSnapshot> readAllReferences() async {
    try {
      final references = await _writes.run(
        'resonance.import.cleanup-references',
        _references.allFileReferences,
      );
      return ImportReferenceSnapshot.complete(references);
    } catch (error, stackTrace) {
      return ImportReferenceSnapshot.unavailable(error, stackTrace);
    }
  }
}
