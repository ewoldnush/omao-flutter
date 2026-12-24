import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/storage/anchored_file_system.dart';
import 'async_exclusive_import_writer.dart';
import 'import_artifact_inventory.dart';
import 'media_support.dart';

typedef ImportTargetName = String Function(int attempt);

class _PreparedFile {
  _PreparedFile(this.record, this.reservation, this.writer);
  final ImportArtifactRecord record;
  final ImportTargetReservation reservation;
  final AsyncExclusiveImportWriter writer;
  bool settled = false;
}

class _ConsumedStreamFailure implements Exception {
  const _ConsumedStreamFailure(this.cause, this.stackTrace);
  final FileSystemException cause;
  final StackTrace stackTrace;

  @override
  String toString() => cause.toString();
}

class ImportPreparationCleanupFailure implements Exception {
  const ImportPreparationCleanupFailure(this.cause, this.cleanupError);
  final Object cause;
  final Object cleanupError;

  @override
  String toString() => 'Write failed: $cause; cleanup: $cleanupError';
}

/// Holds exact file receipts until preparation failure or persistence handoff.
/// It never deletes candidates or performs database operations.
class ImportPreparationArtifacts {
  ImportPreparationArtifacts({
    required String importDirectory,
    this.nativeLibraryPathForTesting,
  }) : importsRoot = p.normalize(p.absolute(importDirectory)),
       inventory = ImportArtifactInventory(
         userRoot: p.dirname(p.normalize(p.absolute(importDirectory))),
         importsRoot: p.normalize(p.absolute(importDirectory)),
         batchId: Object().hashCode.toString(),
       );

  final String importsRoot;
  final String? nativeLibraryPathForTesting;
  final ImportArtifactInventory inventory;
  final List<_PreparedFile> _files = [];
  final Map<String, List<_PreparedFile>> _filesByItem = {};
  final Set<String> _items = {};
  final Map<String, String> _itemByPath = {};

  String? itemForPath(String path) =>
      _itemByPath[p.normalize(p.absolute(path))];

  Iterable<ImportArtifactSnapshot> artifactsForItem(String itemId) sync* {
    for (final file in _filesByItem[itemId] ?? const <_PreparedFile>[]) {
      yield file.record.snapshot;
    }
  }

  void ensureItem(String itemId) {
    if (_items.add(itemId)) inventory.registerItem(itemId);
  }

  void candidate(String itemId, String path, String reason) {
    ensureItem(itemId);
    final normalized = p.normalize(p.absolute(path));
    if (p.isWithin(importsRoot, normalized)) {
      inventory.recordCandidate(
        itemId: itemId,
        path: normalized,
        reason: reason,
      );
      _itemByPath[normalized] = itemId;
    }
  }

  Future<String> writeStream({
    required String itemId,
    required String parent,
    required ImportTargetName nameForAttempt,
    required Stream<List<int>> Function() openStream,
    bool replayable = true,
    bool allowFailureCleanup = true,
  }) async {
    var subscribed = false;
    try {
      return await ResonanceMediaSupport.runWithPendingFsRetry(() async {
        if (subscribed && !replayable) {
          throw StateError('One-shot stream cannot be subscribed again');
        }
        return _write(
          itemId: itemId,
          parent: parent,
          nameForAttempt: nameForAttempt,
          allowFailureCleanup: allowFailureCleanup,
          write: (writer) async {
            final stream = openStream();
            subscribed = true;
            try {
              await writer.addStream(stream);
            } on FileSystemException catch (error, stack) {
              if (!replayable) throw _ConsumedStreamFailure(error, stack);
              rethrow;
            }
          },
        );
      });
    } on _ConsumedStreamFailure catch (failure) {
      Error.throwWithStackTrace(failure.cause, failure.stackTrace);
    }
  }

  Future<String> writeBytes({
    required String itemId,
    required String parent,
    required ImportTargetName nameForAttempt,
    required List<int> bytes,
    bool flush = false,
    bool allowFailureCleanup = true,
  }) => ResonanceMediaSupport.runWithPendingFsRetry(
    () => _write(
      itemId: itemId,
      parent: parent,
      nameForAttempt: nameForAttempt,
      allowFailureCleanup: allowFailureCleanup,
      write: (writer) async {
        await writer.writeBytes(bytes);
        if (flush) await writer.flushToDisk();
        await writer.close();
      },
    ),
  );

  Future<String> _write({
    required String itemId,
    required String parent,
    required ImportTargetName nameForAttempt,
    required Future<void> Function(AsyncExclusiveImportWriter) write,
    required bool allowFailureCleanup,
  }) async {
    ensureItem(itemId);
    final normalizedParent = p.normalize(p.absolute(parent));
    if (normalizedParent != importsRoot &&
        !p.isWithin(importsRoot, normalizedParent)) {
      throw ArgumentError('Output directory is outside imports');
    }
    for (var attempt = 0; attempt <= 100; attempt++) {
      final name = nameForAttempt(attempt);
      final target = p.join(normalizedParent, name);
      final reservation = ImportTargetOccupancy.instance.tryReserve(
        importsRoot: importsRoot,
        targetPath: target,
      );
      if (reservation == null) continue;
      reservation.beginWrite();
      AsyncExclusiveImportWriter writer;
      try {
        writer = await AsyncExclusiveImportWriter.open(
          capturedRoot: inventory.userRoot,
          existingParent: normalizedParent,
          preferredName: name,
          nativeLibraryPathForTesting: nativeLibraryPathForTesting,
        );
      } on ExclusiveFileCreationFailure catch (error) {
        if (error.reason == ExclusiveFileCreationReason.createdButUnconfirmed) {
          reservation.finishWrite(confirmed: false);
          candidate(itemId, target, 'Exclusive create identity is unconfirmed');
          rethrow;
        }
        reservation.finishWrite(confirmed: true);
        reservation.release();
        if (error.reason == ExclusiveFileCreationReason.conflict) continue;
        rethrow;
      } catch (_) {
        // The worker may have created the target before the response was lost.
        reservation.finishWrite(confirmed: false);
        candidate(itemId, target, 'Exclusive create outcome is unknown');
        rethrow;
      }
      final record = inventory.recordExclusiveCreate(
        itemId: itemId,
        path: writer.path,
        reservation: reservation,
      );
      final file = _PreparedFile(record, reservation, writer);
      _files.add(file);
      _filesByItem.putIfAbsent(itemId, () => []).add(file);
      _itemByPath[p.normalize(p.absolute(writer.path))] = itemId;
      try {
        await write(writer);
        await writer.close();
        inventory.recordWriteFinished(record, confirmed: true);
        return writer.path;
      } catch (error, stack) {
        try {
          if (!writer.isClosed && !writer.isStateUnknown) await writer.close();
          inventory.recordWriteFinished(
            record,
            confirmed: writer.isClosed && !writer.isStateUnknown,
          );
          if (record.writeState == ImportArtifactWriteState.finished) {
            if (allowFailureCleanup) {
              await _remove(file);
            } else {
              await writer.releaseRetained();
              reservation.release();
              file.settled = true;
              throw StateError(
                'Partial persisted-stage output retained: $error',
              );
            }
          } else {
            throw StateError('Writer exit is unconfirmed: $error');
          }
        } catch (cleanupError) {
          // Do not retry an operation whose partial target was not safely removed.
          throw ImportPreparationCleanupFailure(error, cleanupError);
        }
        Error.throwWithStackTrace(error, stack);
      }
    }
    throw StateError('File name conflict limit exceeded');
  }

  Future<void> _remove(_PreparedFile file) async {
    if (file.settled) return;
    file.reservation.beginCleanup();
    try {
      await file.writer.removeOwned();
      file.reservation.finishCleanup(confirmed: true);
      file.reservation.release();
      file.settled = true;
    } catch (_) {
      file.reservation.finishCleanup(confirmed: false);
      rethrow;
    }
  }

  /// Only call for items known not to have entered persistence.
  Future<void> cleanupItem(String itemId, {Set<String>? confirmedPaths}) async {
    Object? firstError;
    StackTrace? firstStack;
    for (final file in _filesByItem[itemId] ?? const <_PreparedFile>[]) {
      if (!file.settled &&
          file.record.ownership == ImportArtifactOwnership.owned &&
          file.record.writeState == ImportArtifactWriteState.finished &&
          file.record.activeUses == 0 &&
          !file.record.handedOff &&
          (confirmedPaths == null ||
              confirmedPaths.contains(file.record.path))) {
        try {
          await _remove(file);
        } catch (error, stack) {
          firstError ??= error;
          firstStack ??= stack;
        }
      }
    }
    if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
  }

  /// Release only handles and reservations; files are intentionally retained.
  Future<void> retainAll() async {
    for (final file in _files) {
      if (file.settled || file.writer.isStateUnknown || !file.writer.isClosed) {
        continue;
      }
      try {
        await file.writer.releaseRetained();
        file.reservation.release();
        file.settled = true;
      } catch (_) {
        // Preserve the ticket and file when release cannot be confirmed.
      }
    }
  }
}
