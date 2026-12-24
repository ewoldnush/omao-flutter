import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../core/database/app_database.dart' as db;
import '../../../core/database/daos/resonance_dao.dart';
import '../../../core/storage/media_path_resolver.dart';
import '../../../core/storage/user_database_write_coordinator.dart';
import '../../../core/storage/user_storage_service.dart';
import '../domain/models/import_signal_publication.dart';
import '../domain/repositories/import_signal_publisher.dart';
import '../domain/services/import_signal_publication_gate.dart';

/// Uses the same captured storage/coordinator as the pure rollback adapter.
/// It does not open, read, write or delete the generated signal file.
class ImportSignalPublisherImpl implements ImportSignalPublisher {
  ImportSignalPublisherImpl({
    required ResonanceDao dao,
    required MediaPathResolver paths,
    required UserDatabaseWriteCoordinator writes,
    Object? storageIdentity,
  }) : _dao = dao,
       _paths = paths,
       _writes = writes,
       _storageIdentity = storageIdentity ?? dao;

  factory ImportSignalPublisherImpl.fromStorage(UserStorageService storage) =>
      ImportSignalPublisherImpl(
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
  final Object _storageIdentity;

  bool _insideImports(String value) =>
      p.isAbsolute(value) &&
      !value.contains('\u0000') &&
      !p.split(value).contains('..') &&
      p.isWithin(p.normalize(_paths.importDirectory), p.normalize(value));

  @override
  Future<ImportSignalPublicationResult> publish({
    required ImportSignalPublicationGate gate,
    required ImportSignalUseLease use,
    required int entryId,
    required String mediaPath,
    required String signalPath,
  }) {
    if (!identical(gate.storageIdentity, _storageIdentity) ||
        !identical(gate.writeCoordinatorIdentity, _writes) ||
        entryId <= 0 ||
        !_insideImports(mediaPath) ||
        !_insideImports(signalPath)) {
      return Future.value(
        const ImportSignalPublicationResult(
          status: ImportSignalPublicationStatus.bindingMismatch,
        ),
      );
    }
    final publication = gate.tryQueuePublication(
      use: use,
      entryId: entryId,
      mediaPath: mediaPath,
    );
    if (publication == null) {
      return Future.value(
        const ImportSignalPublicationResult(
          status: ImportSignalPublicationStatus.skipped,
        ),
      );
    }
    return _publishQueued(
      gate: gate,
      publication: publication,
      entryId: entryId,
      mediaPath: p.normalize(mediaPath),
      signalPath: p.normalize(signalPath),
    );
  }

  Future<ImportSignalPublicationResult> _publishQueued({
    required ImportSignalPublicationGate gate,
    required ImportQueuedSignalPublication publication,
    required int entryId,
    required String mediaPath,
    required String signalPath,
  }) async {
    var outcomeUnknown = true;
    try {
      final result = await _writes.run(
        'resonance.import.signal-publish',
        () async {
          // The action runs again for each busy retry. A gate closed meanwhile
          // must reject the retry before any new database transaction starts.
          if (!gate.canPublish(publication)) {
            return const ImportSignalPublicationResult(
              status: ImportSignalPublicationStatus.skipped,
            );
          }
          Object? bodyError;
          try {
            return await _dao.transaction(() async {
              try {
                final row = await _dao.getEntry(entryId);
                final storedMedia = _paths.toStoredPath(mediaPath);
                if (row == null ||
                    (row.filePath != storedMedia &&
                        !(p.isAbsolute(row.filePath) &&
                            p.normalize(row.filePath) == mediaPath))) {
                  return const ImportSignalPublicationResult(
                    status: ImportSignalPublicationStatus.bindingMismatch,
                  );
                }
                await _dao.insertSignalFile(
                  db.SignalFilesCompanion.insert(
                    entryId: entryId,
                    filePath: _paths.toStoredPath(signalPath),
                  ),
                );
                return const ImportSignalPublicationResult(
                  status: ImportSignalPublicationStatus.published,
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
                rethrow;
              }
              return ImportSignalPublicationResult(
                status: ImportSignalPublicationStatus.notConfirmed,
                cause: error,
                stackTrace: stackTrace,
              );
            }
            return ImportSignalPublicationResult(
              status: ImportSignalPublicationStatus.outcomeUnknown,
              cause: error,
              stackTrace: stackTrace,
            );
          }
        },
      );
      outcomeUnknown =
          result.status == ImportSignalPublicationStatus.outcomeUnknown;
      return result;
    } on UserDatabaseWriteLeaseExpiredException catch (error, stackTrace) {
      outcomeUnknown = false;
      return ImportSignalPublicationResult(
        status: ImportSignalPublicationStatus.skipped,
        cause: error,
        stackTrace: stackTrace,
      );
    } on UserDatabaseWriteRetryExhaustedException catch (error, stackTrace) {
      outcomeUnknown = false;
      return ImportSignalPublicationResult(
        status: ImportSignalPublicationStatus.notConfirmed,
        cause: error,
        stackTrace: stackTrace,
      );
    } catch (error, stackTrace) {
      return ImportSignalPublicationResult(
        status: ImportSignalPublicationStatus.outcomeUnknown,
        cause: error,
        stackTrace: stackTrace,
      );
    } finally {
      gate.finishPublication(publication, outcomeUnknown: outcomeUnknown);
    }
  }
}
