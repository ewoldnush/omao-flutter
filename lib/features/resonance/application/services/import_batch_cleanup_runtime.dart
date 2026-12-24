import 'dart:async';
import 'dart:ffi';

import 'package:path/path.dart' as p;

import '../../../../core/logging/app_logger.dart';
import '../../../../core/storage/anchored_file_system.dart';
import '../../../../core/storage/anchored_resource_identity.dart';
import '../../../../core/storage/media_path_resolver.dart';
import '../../../../core/storage/resource_identity.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../data/import_cleanup_database_impl.dart';
import '../../data/import_signal_publisher_impl.dart';
import '../../domain/models/import_cleanup_contract.dart';
import '../../domain/models/import_result.dart';
import '../../domain/models/import_signal_publication.dart';
import '../../domain/models/import_transaction_contract.dart';
import '../../domain/repositories/resonance_repository.dart';
import 'audio_analysis_service.dart';
import 'import_artifact_inventory.dart';
import 'import_local_cleanup_context.dart';
import 'import_preparation_artifacts.dart';
import 'import_service.dart' show ImportCancellationToken;
import 'import_signal_file_saver.dart';

/// Owns one import's asynchronous cleanup state after preparation. It never
/// waits for analysis on the foreground path and never consults current user.
class ImportBatchCleanupRuntime {
  ImportBatchCleanupRuntime({
    required this.storage,
    required this.artifacts,
    required this.cancellation,
    required List<ImportedItem> items,
  }) : database = ImportCleanupDatabaseImpl.fromStorage(storage),
       publisher = ImportSignalPublisherImpl.fromStorage(storage),
       _capturedDatabase = storage.db {
    if (p.normalize(p.absolute(storage.importDirectory)) !=
        artifacts.importsRoot) {
      throw StateError('Captured storage and import artifacts do not match');
    }
    context = ImportLocalCleanupContext(
      inventory: artifacts.inventory,
      storageIdentity: storage,
      writeCoordinatorIdentity: storage.writeCoordinator,
      isCancelled: () => cancellation.isCancelled,
      isStorageValid: _storageIsValid,
    );
    rollback = ImportLocalRollbackCoordinator(
      context: context,
      database: database,
    );
    final seen = <String>{};
    for (var i = 0; i < items.length; i++) {
      var id = artifacts.itemForPath(items[i].filePath);
      if (id == null || !seen.add(id)) {
        id = 'unbound-$i';
        artifacts.ensureItem(id);
        seen.add(id);
      }
      itemIds.add(id);
      context.registerItem(id);
    }
    _subscription = context.readyNotifications.listen((_) => _startDrain());
  }

  final UserStorageService storage;
  final ImportPreparationArtifacts artifacts;
  final ImportCancellationToken cancellation;
  final ImportCleanupDatabaseImpl database;
  final ImportSignalPublisherImpl publisher;
  final Object _capturedDatabase;
  final List<String> itemIds = [];
  late final ImportLocalCleanupContext context;
  late final ImportLocalRollbackCoordinator rollback;
  late final StreamSubscription<void> _subscription;
  final Completer<void> _finished = Completer<void>();
  bool _foregroundDone = false;
  bool _backgroundDone = true;
  bool _draining = false;
  bool _releaseStarted = false;

  /// Completes when foreground, background and eligible cleanup all drain.
  /// The foreground import does not wait for this future.
  Future<void> get completion => _finished.future;

  bool _storageIsValid() {
    try {
      return identical(storage.db, _capturedDatabase);
    } catch (_) {
      return false;
    }
  }

  void beginBatchCleanup() {
    context.beginBatchCleanup();
    _startDrain();
  }

  Future<void> rollbackAll() async {
    beginBatchCleanup();
    for (final itemId in itemIds) {
      final result = await rollback.rollbackItem(itemId);
      _logRollback(result);
    }
    _startDrain();
  }

  Future<void> failItemAndUnstarted(String failedItemId) async {
    context.beginCleanup(failedItemId);
    closeUnstarted();
    final result = await rollback.rollbackItem(failedItemId);
    _logRollback(result);
    _startDrain();
  }

  void _logRollback(ImportLocalRollbackResult result) {
    if (result.status == ImportLocalRollbackStatus.notConfirmed ||
        result.status == ImportLocalRollbackStatus.outcomeUnknown) {
      AppLogger().warning(
        '[Import] database rollback not confirmed: ${result.status}',
      );
    }
  }

  /// An outer failure can occur before the persistence loop itself starts.
  void closeUnstarted() {
    for (final itemId in itemIds) {
      if (artifacts.inventory.item(itemId).databaseState ==
          ImportItemDatabaseState.notPersisted) {
        context.beginCleanup(itemId);
      }
    }
    _startDrain();
  }

  /// Starts at the existing background-generation location; each item must
  /// acquire use synchronously before its first database or analysis await.
  void startBackgroundSignals({
    required ResonanceRepository repository,
    required AudioAnalysisService analysis,
  }) {
    _backgroundDone = false;
    unawaited(_runBackgroundSignals(repository, analysis));
  }

  Future<void> _runBackgroundSignals(
    ResonanceRepository repository,
    AudioAnalysisService analysis,
  ) async {
    try {
      for (final itemId in itemIds) {
        final use = context.tryAcquireUse(itemId);
        if (use == null) continue;
        try {
          final item = artifacts.inventory.item(itemId);
          final entryId = item.entryId;
          final mediaPath = item.mediaBinding;
          if (entryId == null || mediaPath == null) continue;
          final existing = await repository.getSignalFilePathForEntry(entryId);
          if (existing != null) continue;
          final entry = await repository.getEntry(entryId);
          if (entry == null ||
              p.normalize(entry.filePath) != p.normalize(mediaPath)) {
            continue;
          }
          final saver = ImportSignalFileSaver(
            artifacts: artifacts,
            itemId: itemId,
            entryId: entryId,
          );
          final output = await analysis.analyzeAndSaveForImport(
            audioFilePath: mediaPath,
            saveValidatedJson: saver.saveValidatedJson,
          );
          final result = await publisher.publish(
            gate: context,
            use: use,
            entryId: entryId,
            mediaPath: mediaPath,
            signalPath: output,
          );
          if (result.status != ImportSignalPublicationStatus.published &&
              result.status != ImportSignalPublicationStatus.skipped) {
            AppLogger().warning(
              '[Import] signal publication not confirmed: ${result.status}',
            );
          }
        } catch (error) {
          AppLogger().warning(
            '[Import] background signal generation failed: $error',
          );
        } finally {
          try {
            use.release();
          } catch (error) {
            // An unresolved publication retains the use and its files.
            AppLogger().warning(
              '[Import] background use release deferred: $error',
            );
          }
        }
      }
    } finally {
      _backgroundDone = true;
      _startDrain();
    }
  }

  void finishForeground() {
    _foregroundDone = true;
    _startDrain();
  }

  void _startDrain() {
    if (_draining || _releaseStarted) return;
    _draining = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      while (true) {
        final itemId = context.takeReadyForEvaluation();
        if (itemId == null) break;
        // A persisted entry may have been observed by consumers outside this
        // local context. Without their use barriers, retain its files.
        if (artifacts.inventory.item(itemId).databaseState !=
            ImportItemDatabaseState.notPersisted) {
          AppLogger().warning(
            '[Import] file cleanup deferred: external use is unconfirmed',
          );
          continue;
        }
        final snapshot = await database.readAllReferences();
        if (snapshot.status != ImportReferenceSnapshotStatus.complete ||
            !_storageIsValid()) {
          AppLogger().warning(
            '[Import] file cleanup deferred: reference snapshot unavailable',
          );
          continue;
        }
        try {
          if (snapshot.references.isEmpty) {
            await artifacts.cleanupItem(itemId);
          } else {
            final paths = await _unreferencedOwnedPaths(
              itemId,
              snapshot.references,
            );
            if (_storageIsValid() && paths.isNotEmpty) {
              await artifacts.cleanupItem(itemId, confirmedPaths: paths);
            } else {
              AppLogger().warning(
                '[Import] file cleanup deferred: references or identities are ambiguous',
              );
            }
          }
        } catch (error) {
          AppLogger().warning('[Import] deferred file cleanup: $error');
        }
      }
    } catch (error) {
      AppLogger().warning('[Import] cleanup evaluation deferred: $error');
    } finally {
      _draining = false;
      final allUsesEnded = itemIds.every(
        (itemId) =>
            context.activeUses(itemId) == 0 &&
            context.pendingPublications(itemId) == 0,
      );
      if (_foregroundDone &&
          _backgroundDone &&
          allUsesEnded &&
          !_releaseStarted) {
        context.sealNewUses();
        _releaseStarted = true;
        try {
          await artifacts.retainAll();
          await _subscription.cancel();
          await context.closeNotifications();
        } catch (error) {
          AppLogger().warning(
            '[Import] retained handle release deferred: $error',
          );
        } finally {
          if (!_finished.isCompleted) _finished.complete();
        }
      }
    }
  }

  /// Compare retained filesystem identities rather than guessing path or name
  /// equality. Missing, historical or otherwise ambiguous references keep the
  /// candidate; this runs only for items that were never published in SQL.
  Future<Set<String>> _unreferencedOwnedPaths(
    String itemId,
    List<MediaFileReference> references,
  ) async {
    try {
      final libraryPath = artifacts.nativeLibraryPathForTesting;
      final fileSystem =
          libraryPath == null
              ? AnchoredFileSystem()
              : AnchoredFileSystem(
                library: DynamicLibrary.open(libraryPath),
                allocator: DynamicLibrary.process(),
              );
      final backend = AnchoredResourceIdentityBackend(
        userRoot: storage.userRoot,
        fileSystem: fileSystem,
      );
      final resolver = MediaPathResolver(
        userRoot: storage.userRoot,
        importDirectory: storage.importDirectory,
        avatarDirectory: storage.avatarDirectory,
      );
      final candidates = <ResourceIdentityAnchor>[];
      try {
        for (final reference in references) {
          final raw = reference.storedPath;
          if (raw.isEmpty ||
              raw.trim() != raw ||
              raw.contains('\u0000') ||
              raw.contains('\\') ||
              p.split(raw).contains('..') ||
              (p.isAbsolute(raw) &&
                  !p.isWithin(storage.userRoot, p.normalize(raw))) ||
              (!p.isAbsolute(raw) && p.split(raw).length == 1)) {
            return {};
          }
          final result = await backend.open(resolver.resolve(raw));
          if (result.status != ResourceIdentityStatus.confirmed ||
              result.anchor == null) {
            return {};
          }
          candidates.add(result.anchor!);
        }
        final result = <String>{};
        for (final artifact in artifacts.artifactsForItem(itemId)) {
          if (artifact.ownership != ImportArtifactOwnership.owned ||
              artifact.writeState != ImportArtifactWriteState.finished ||
              artifact.handedOff ||
              artifact.activeUses != 0) {
            continue;
          }
          final identity = await backend.open(artifact.path);
          if (identity.status != ResourceIdentityStatus.confirmed ||
              identity.anchor == null) {
            continue;
          }
          final target = identity.anchor!;
          try {
            var safe = await target.revalidate();
            for (final reference in candidates) {
              if (!await reference.revalidate() ||
                  reference.objectKey == target.objectKey) {
                safe = false;
                break;
              }
            }
            if (safe) result.add(artifact.path);
          } finally {
            await target.close();
          }
        }
        return result;
      } finally {
        for (final candidate in candidates) {
          await candidate.close();
        }
      }
    } catch (_) {
      return {};
    }
  }
}
