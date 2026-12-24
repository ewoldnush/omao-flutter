import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../core/database/app_database.dart' as db;
import '../../../core/database/daos/resonance_dao.dart';
import '../../../core/storage/media_path_resolver.dart';
import '../../../core/storage/user_database_write_coordinator.dart';
import '../domain/models/audio_entry.dart';
import '../domain/models/import_transaction_contract.dart';
import '../domain/models/subtitle.dart';
import '../domain/repositories/import_transaction_repository.dart';

/// An additive, database-only entry point; existing import/delete flows remain
/// unchanged until their resource lifecycle coordination is ready.
class ImportTransactionRepositoryImpl implements ImportTransactionRepository {
  ImportTransactionRepositoryImpl(this._dao, this._paths, this._writes);

  final ResonanceDao _dao;
  final MediaPathResolver _paths;
  final UserDatabaseWriteCoordinator _writes;

  bool _isManagedImportPath(String path) {
    final normalized = p.normalize(path);
    return p.isAbsolute(normalized) &&
        p.isWithin(p.normalize(_paths.importDirectory), normalized);
  }

  Future<T> _write<T>(String operation, Future<T> Function() action) async {
    try {
      return await _writes.run(operation, () async {
        Object? actionError;
        try {
          return await _dao.transaction(() async {
            try {
              return await action();
            } catch (error) {
              actionError = error;
              rethrow;
            }
          });
        } catch (error, stackTrace) {
          // Drift rethrows the same action error only after rollback succeeds;
          // a rollback error is wrapped separately. Commit/start failures can
          // include an uncertain outcome and never enter the retry path.
          if (identical(error, actionError)) {
            if (error is SqliteException &&
                (error.resultCode == SqlError.SQLITE_BUSY ||
                    error.resultCode == SqlError.SQLITE_LOCKED)) {
              rethrow;
            }
            throw ImportTransactionFailure(
              kind:
                  error is ImportTransactionCancelled
                      ? ImportTransactionFailureKind.cancelled
                      : ImportTransactionFailureKind.aborted,
              cause: error,
              stackTrace: stackTrace,
            );
          }
          throw ImportTransactionFailure(
            kind: ImportTransactionFailureKind.outcomeUnknown,
            cause: error,
            stackTrace: stackTrace,
          );
        }
      });
    } on UserDatabaseWriteLeaseExpiredException catch (error, stackTrace) {
      throw ImportTransactionFailure(
        kind: ImportTransactionFailureKind.cancelled,
        cause: error,
        stackTrace: stackTrace,
      );
    } on UserDatabaseWriteRetryExhaustedException catch (error, stackTrace) {
      throw ImportTransactionFailure(
        kind: ImportTransactionFailureKind.aborted,
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<List<ImportedDatabaseItem>> persistBatch(
    PreparedImportBatch batch, {
    required void Function() beforeCommit,
  }) async {
    final identities = <String>{};
    final mediaPaths = <String>{};
    for (final item in batch.items) {
      if (item.itemId.isEmpty || !identities.add(item.itemId)) {
        throw ArgumentError('Duplicate or empty import item identity');
      }
      if (item.entry.id != 0 ||
          !_isManagedImportPath(item.entry.filePath) ||
          !mediaPaths.add(_paths.toStoredPath(item.entry.filePath))) {
        throw ArgumentError('Import media paths must be unique and nonempty');
      }
      final kinds = <ImportResourceKind>{};
      for (final resource in item.resources) {
        if (!_isManagedImportPath(resource.filePath) ||
            !kinds.add(resource.kind)) {
          throw ArgumentError('Duplicate or empty prepared resource');
        }
        if (resource.kind == ImportResourceKind.subtitle &&
            (resource.language == null || resource.subtitleFormat == null)) {
          throw ArgumentError('Subtitle language and format are required');
        }
      }
      if (item.entry.coverPath != null || item.entry.signalFilePath != null) {
        throw ArgumentError('Prepared resources must use resource bindings');
      }
    }

    return _write('resonance.import.batch', () async {
      final existing = await _dao.getAllEntries();
      final existingPaths =
          existing.map((entry) => _paths.resolve(entry.filePath)).toSet();
      final results = <ImportedDatabaseItem>[];
      for (final item in batch.items) {
        final entry = item.entry;
        if (existingPaths.contains(
          _paths.resolve(_paths.toStoredPath(entry.filePath)),
        )) {
          throw StateError('Prepared media path is already referenced');
        }
        PreparedImportResource? cover;
        for (final resource in item.resources) {
          if (resource.kind == ImportResourceKind.cover) cover = resource;
        }
        final entryId = await _dao.insertEntry(
          db.AudioEntriesCompanion.insert(
            title: entry.title,
            filePath: _paths.toStoredPath(entry.filePath),
            coverPath: Value(
              cover == null ? null : _paths.toStoredPath(cover.filePath),
            ),
            durationMs: Value(entry.durationMs),
            mediaType: Value(entry.mediaType),
            artist: Value(entry.artist),
            album: Value(entry.album),
            createdAt:
                entry.createdAt == null
                    ? const Value.absent()
                    : Value(entry.createdAt!),
          ),
        );
        for (final resource in item.resources) {
          final path = _paths.toStoredPath(resource.filePath);
          switch (resource.kind) {
            case ImportResourceKind.cover:
              break;
            case ImportResourceKind.subtitle:
              await _dao.insertSubtitle(
                db.SubtitlesCompanion.insert(
                  entryId: entryId,
                  language: resource.language!,
                  filePath: path,
                  format: Value(resource.subtitleFormat!.name),
                ),
              );
            case ImportResourceKind.signal:
              await _dao.insertSignalFile(
                db.SignalFilesCompanion.insert(
                  entryId: entryId,
                  filePath: path,
                ),
              );
            case ImportResourceKind.script:
              await _dao.insertScriptFile(
                db.ScriptFilesCompanion.insert(
                  entryId: entryId,
                  filePath: path,
                ),
              );
          }
        }
        results.add(
          ImportedDatabaseItem(itemId: item.itemId, entryId: entryId),
        );
      }
      beforeCommit();
      return List.unmodifiable(results);
    });
  }

  @override
  Future<List<MediaFileReference>> allFileReferences() =>
      _dao.transaction(_readReferences);

  Future<List<MediaFileReference>> _readReferences() async {
    final refs = <MediaFileReference>[];
    void add(String table, int id, String field, String? path) {
      if (path != null) {
        refs.add(
          MediaFileReference(
            table: table,
            recordId: id,
            field: field,
            storedPath: path,
          ),
        );
      }
    }

    for (final row in await _dao.getAllEntries()) {
      add('audio_entries', row.id, 'filePath', row.filePath);
      add('audio_entries', row.id, 'coverPath', row.coverPath);
      add('audio_entries', row.id, 'signalFilePath', row.signalFilePath);
    }
    for (final row in await _dao.getAllCollections()) {
      add('audio_collections', row.id, 'coverPath', row.coverPath);
    }
    for (final row in await _dao.getAllSubtitles()) {
      add('subtitles', row.id, 'filePath', row.filePath);
    }
    for (final row in await _dao.getAllSignalFiles()) {
      add('signal_files', row.id, 'filePath', row.filePath);
    }
    for (final row in await _dao.getAllScriptFiles()) {
      add('script_files', row.id, 'filePath', row.filePath);
    }
    return List.unmodifiable(refs);
  }

  @override
  Future<Map<String, List<MediaFileReference>>> referencesForMediaPaths(
    List<String> paths,
  ) async {
    final refs = await allFileReferences();
    return {
      for (final path in paths)
        path: List.unmodifiable(
          refs.where((ref) => ref.storedPath == _paths.toStoredPath(path)),
        ),
    };
  }

  @override
  Future<Map<String, List<ImportedDatabaseSnapshot>>> snapshotsForMediaPaths(
    List<String> paths,
  ) => _dao.transaction(() async {
    final result = <String, List<ImportedDatabaseSnapshot>>{
      for (final path in paths) path: [],
    };
    final entries = await _dao.getAllEntries();
    for (final row in entries) {
      final matching = paths.where(
        (path) => row.filePath == _paths.toStoredPath(path),
      );
      if (matching.isEmpty) continue;
      final resources = <PreparedImportResource>[];
      if (row.coverPath != null) {
        resources.add(
          PreparedImportResource(
            kind: ImportResourceKind.cover,
            filePath: _paths.resolve(row.coverPath!),
          ),
        );
      }
      for (final subtitle in await _dao.getSubtitlesForEntry(row.id)) {
        resources.add(
          PreparedImportResource(
            kind: ImportResourceKind.subtitle,
            filePath: _paths.resolve(subtitle.filePath),
            language: subtitle.language,
            subtitleFormat: SubtitleFormat.values.byName(subtitle.format),
          ),
        );
      }
      for (final signal in await _dao.getSignalFilesForEntries([row.id])) {
        resources.add(
          PreparedImportResource(
            kind: ImportResourceKind.signal,
            filePath: _paths.resolve(signal.filePath),
          ),
        );
      }
      for (final script in await _dao.getScriptFilesForEntries([row.id])) {
        resources.add(
          PreparedImportResource(
            kind: ImportResourceKind.script,
            filePath: _paths.resolve(script.filePath),
          ),
        );
      }
      final snapshot = ImportedDatabaseSnapshot(
        entry: AudioEntry(
          id: row.id,
          title: row.title,
          filePath: _paths.resolve(row.filePath),
          coverPath:
              row.coverPath == null ? null : _paths.resolve(row.coverPath!),
          signalFilePath:
              row.signalFilePath == null
                  ? null
                  : _paths.resolve(row.signalFilePath!),
          durationMs: row.durationMs,
          mediaType: row.mediaType,
          artist: row.artist,
          album: row.album,
          createdAt: row.createdAt,
        ),
        resources: resources,
      );
      for (final path in matching) {
        result[path]!.add(snapshot);
      }
    }
    return {
      for (final entry in result.entries)
        entry.key: List.unmodifiable(entry.value),
    };
  });

  @override
  Future<ReleasedMediaReferences> deleteEntries(List<int> entryIds) =>
      _write('resonance.import.delete', () async {
        final ids = entryIds.toSet();
        final refs = await _readReferences();
        final subtitles = await _dao.getSubtitlesForEntries(entryIds);
        final signals = await _dao.getSignalFilesForEntries(entryIds);
        final scripts = await _dao.getScriptFilesForEntries(entryIds);
        final subtitleIds = subtitles.map((row) => row.id).toSet();
        final signalIds = signals.map((row) => row.id).toSet();
        final scriptIds = scripts.map((row) => row.id).toSet();
        final removed =
            refs
                .where(
                  (ref) =>
                      (ref.table == 'audio_entries' &&
                          ids.contains(ref.recordId)) ||
                      (ref.table == 'subtitles' &&
                          subtitleIds.contains(ref.recordId)) ||
                      (ref.table == 'signal_files' &&
                          signalIds.contains(ref.recordId)) ||
                      (ref.table == 'script_files' &&
                          scriptIds.contains(ref.recordId)),
                )
                .toList();
        await _dao.deleteEntriesCompletely(entryIds);
        return ReleasedMediaReferences(removed);
      });

  @override
  Future<ReleasedMediaReferences> replaceResource({
    required int ownerId,
    required ImportResourceKind kind,
    required String newPath,
    String? language,
    String? subtitleFormat,
    bool collectionCover = false,
  }) => _write('resonance.import.replace', () async {
    if (!_isManagedImportPath(newPath)) {
      throw ArgumentError('Resource path must be inside imports');
    }
    if (collectionCover && kind != ImportResourceKind.cover) {
      throw ArgumentError('Invalid collection resource');
    }
    final all = await _readReferences();
    final path = _paths.toStoredPath(newPath);
    final removed = <MediaFileReference>[];
    if (collectionCover) {
      final row = await _dao.getCollection(ownerId);
      if (row == null) throw StateError('Collection not found');
      removed.addAll(
        all.where(
          (ref) =>
              ref.table == 'audio_collections' &&
              ref.recordId == ownerId &&
              ref.field == 'coverPath',
        ),
      );
      await _dao.updateCollection(
        row.toCompanion(true).copyWith(coverPath: Value(path)),
      );
    } else {
      final row = await _dao.getEntry(ownerId);
      if (row == null) throw StateError('Audio entry not found');
      switch (kind) {
        case ImportResourceKind.cover:
          removed.addAll(
            all.where(
              (ref) =>
                  ref.table == 'audio_entries' &&
                  ref.recordId == ownerId &&
                  ref.field == 'coverPath',
            ),
          );
          await _dao.updateEntry(
            row.toCompanion(true).copyWith(coverPath: Value(path)),
          );
        case ImportResourceKind.subtitle:
          if (language == null || subtitleFormat == null) {
            throw ArgumentError('Subtitle language and format are required');
          }
          final rows = await _dao.getSubtitlesForEntry(ownerId);
          final ids = rows.map((r) => r.id).toSet();
          removed.addAll(
            all.where(
              (ref) => ref.table == 'subtitles' && ids.contains(ref.recordId),
            ),
          );
          await _dao.deleteSubtitlesForEntry(ownerId);
          await _dao.insertSubtitle(
            db.SubtitlesCompanion.insert(
              entryId: ownerId,
              language: language,
              filePath: path,
              format: Value(subtitleFormat),
            ),
          );
        case ImportResourceKind.signal:
          final rows = await _dao.getSignalFilesForEntries([ownerId]);
          final ids = rows.map((r) => r.id).toSet();
          removed.addAll(
            all.where(
              (ref) =>
                  ref.table == 'signal_files' && ids.contains(ref.recordId),
            ),
          );
          await _dao.insertSignalFile(
            db.SignalFilesCompanion.insert(entryId: ownerId, filePath: path),
          );
        case ImportResourceKind.script:
          final rows = await _dao.getScriptFilesForEntries([ownerId]);
          final ids = rows.map((r) => r.id).toSet();
          removed.addAll(
            all.where(
              (ref) =>
                  ref.table == 'script_files' && ids.contains(ref.recordId),
            ),
          );
          await _dao.deleteScriptFilesForEntry(ownerId);
          await _dao.insertScriptFile(
            db.ScriptFilesCompanion.insert(entryId: ownerId, filePath: path),
          );
      }
    }
    return ReleasedMediaReferences(removed);
  });
}
