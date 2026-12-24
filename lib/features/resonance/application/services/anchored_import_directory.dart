import 'dart:async';
import 'dart:typed_data';

import '../../../../core/storage/anchored_file_system.dart';
import 'import_artifact_lifecycle.dart';

/// An OS-backed handle must keep the allocated directory anchored until close.
/// Implementations create files exclusively relative to that handle, never by
/// resolving an unchecked path, and validate ownership again before cleanup.
abstract interface class AnchoredImportDirectoryHandle {
  String get path;
  Future<AnchoredImportFileWriter> createExclusive(String name);
  Future<void> cleanupOwned();
}

abstract interface class AnchoredCommittedDirectoryHandle {
  Future<void> releaseCommitted();
}

abstract interface class AnchoredNativeDirectoryHandle {
  AnchoredNativeTask beginNativeOutput();
  Future<String?> finishNativeOutput(AnchoredNativeTask task);
}

abstract interface class AnchoredImportFileWriter {
  Future<void> write(List<int> bytes);
  Future<void> close();
}

/// Budget checks are performed before each chunk and acknowledged only after
/// the platform writer reports completion of that chunk.
abstract interface class ImportChunkBudget {
  Future<void> beforeWrite(int bytes);
  Future<void> afterWrite(int bytes);
}

abstract interface class AbortableImportChunkBudget {
  Future<void> abandonPendingAfterWriterExit();
}

class ImportArtifactWriteCancelled implements Exception {
  const ImportArtifactWriteCancelled();
}

/// Adapts an anchored platform directory to the artifact lifecycle.
class AnchoredImportDirectory
    implements
        ImportOwnedDirectory,
        ImportCommittedDirectory,
        ImportNativeOutputDirectory {
  AnchoredImportDirectory({required this.handle, required this.budget});

  final AnchoredImportDirectoryHandle handle;
  final ImportChunkBudget budget;
  StreamIterator<List<int>>? _iterator;
  Future<void>? _writerExited;
  bool _cancelled = false;
  bool _used = false;

  @override
  String get path => handle.path;

  @override
  AnchoredNativeTask beginNativeOutput() {
    if (_used || _cancelled || handle is! AnchoredNativeDirectoryHandle) {
      throw StateError('Directory is not available for native output');
    }
    _used = true;
    return (handle as AnchoredNativeDirectoryHandle).beginNativeOutput();
  }

  @override
  Future<String?> finishNativeOutput(AnchoredNativeTask task) =>
      (handle as AnchoredNativeDirectoryHandle).finishNativeOutput(task);

  @override
  Future<void> copyFrom(Stream<List<int>> input, String outputName) {
    if (_used || _cancelled) {
      throw StateError('Directory is no longer writable');
    }
    _used = true;
    final done = Completer<void>();
    _writerExited = done.future;
    return _copy(input, outputName).whenComplete(done.complete);
  }

  Future<void> _copy(Stream<List<int>> input, String outputName) async {
    AnchoredImportFileWriter? writer;
    final iterator = StreamIterator(input);
    _iterator = iterator;
    try {
      if (_cancelled) throw const ImportArtifactWriteCancelled();
      writer = await handle.createExclusive(outputName);
      const maxChunkBytes = 1024 * 1024;
      final buffer = Uint8List(maxChunkBytes);
      var buffered = 0;

      Future<void> flush() async {
        if (buffered == 0) return;
        final part = Uint8List.sublistView(buffer, 0, buffered);
        await budget.beforeWrite(part.length);
        if (_cancelled) throw const ImportArtifactWriteCancelled();
        await writer!.write(part);
        await budget.afterWrite(part.length);
        if (_cancelled) throw const ImportArtifactWriteCancelled();
        buffered = 0;
      }

      while (await iterator.moveNext()) {
        if (_cancelled) throw const ImportArtifactWriteCancelled();
        final chunk = iterator.current;
        if (chunk is! Uint8List) {
          for (final byte in chunk) {
            if (byte < 0 || byte > 255) throw RangeError('Invalid byte');
          }
        }
        var offset = 0;
        while (offset < chunk.length) {
          final remaining = maxChunkBytes - buffered;
          final count =
              chunk.length - offset < remaining
                  ? chunk.length - offset
                  : remaining;
          buffer.setRange(buffered, buffered + count, chunk, offset);
          buffered += count;
          offset += count;
          if (buffered == maxChunkBytes) await flush();
        }
      }
      if (_cancelled) throw const ImportArtifactWriteCancelled();
      await flush();
    } finally {
      try {
        await iterator.cancel();
      } finally {
        _iterator = null;
        await writer?.close();
        final currentBudget = budget;
        if (currentBudget is AbortableImportChunkBudget) {
          await (currentBudget as AbortableImportChunkBudget)
              .abandonPendingAfterWriterExit();
        }
      }
    }
  }

  @override
  Future<void> cancelAndWait() async {
    _cancelled = true;
    await _iterator?.cancel();
    await _writerExited;
  }

  @override
  Future<void> cleanup() async {
    await _writerExited;
    await handle.cleanupOwned();
    final currentBudget = budget;
    if (currentBudget is AbortableImportChunkBudget) {
      await (currentBudget as AbortableImportChunkBudget)
          .abandonPendingAfterWriterExit();
    }
  }

  @override
  Future<void> releaseCommitted() async {
    await _writerExited;
    final committed = handle;
    if (committed is! AnchoredCommittedDirectoryHandle) {
      throw StateError('Committed handle release is unavailable');
    }
    await (committed as AnchoredCommittedDirectoryHandle).releaseCommitted();
  }
}
