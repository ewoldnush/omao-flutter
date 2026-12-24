import '../../../../core/storage/anchored_file_system.dart';
import '../../domain/models/import_transaction_contract.dart';

enum ImportArtifactState {
  allocated,
  writing,
  prepared,
  referenced,
  cleaning,
  cleaned,
}

/// A platform implementation must use an exclusive directory creation result
/// and retain an identity anchor. It must reject links, replacement and any
/// output that escapes the allocated directory. No path-only fallback is safe.
abstract interface class ImportOwnedDirectoryBackend {
  Future<ImportOwnedDirectory> allocate({
    required ImportStorageScope scope,
    required String itemId,
    required ImportArtifactKind kind,
  });
}

abstract interface class ImportOwnedDirectory {
  String get path;

  /// Completes only after all writes have stopped and handles are closed.
  Future<void> copyFrom(Stream<List<int>> input, String outputName);

  /// Requests cancellation and completes after the writer really exits.
  Future<void> cancelAndWait();

  /// Removes only objects whose ownership and identities remain confirmed.
  Future<void> cleanup();
}

abstract interface class ImportCommittedDirectory {
  /// Releases only local handles after a confirmed database commit.
  Future<void> releaseCommitted();
}

abstract interface class ImportNativeOutputDirectory {
  AnchoredNativeTask beginNativeOutput();
  Future<String?> finishNativeOutput(AnchoredNativeTask task);
}

class ImportArtifactTaskCancelled implements Exception {
  const ImportArtifactTaskCancelled();
}

class ImportNativeFinalizationFailure implements Exception {
  const ImportNativeFinalizationFailure({
    required this.finalizationError,
    required this.finalizationStackTrace,
    this.nativeError,
    this.nativeStackTrace,
  });
  final Object finalizationError;
  final StackTrace finalizationStackTrace;
  final Object? nativeError;
  final StackTrace? nativeStackTrace;
}

/// Owns state transitions; no production backend is implied by this class.
class ImportArtifactLifecycle implements ImportArtifactAllocator {
  ImportArtifactLifecycle({required this.scope, required this.backend});

  final ImportStorageScope scope;
  final ImportOwnedDirectoryBackend backend;

  @override
  Future<OwnedImportArtifact> allocate(
    String itemId,
    ImportArtifactKind kind,
  ) async {
    final directory = await backend.allocate(
      scope: scope,
      itemId: itemId,
      kind: kind,
    );
    return OwnedImportArtifact._(directory);
  }
}

class OwnedImportArtifact implements ImportArtifactHandle {
  OwnedImportArtifact._(this._directory);

  final ImportOwnedDirectory _directory;
  ImportArtifactState _state = ImportArtifactState.allocated;
  Future<void>? _write;
  Future<void>? _cleanup;
  bool _writerMayBeActive = false;
  Object? _lastCleanupError;

  @override
  String get path => _directory.path;
  ImportArtifactState get state => _state;
  Object? get lastCleanupError => _lastCleanupError;

  Future<void> copyFrom(Stream<List<int>> input, String outputName) async {
    if (_state != ImportArtifactState.allocated ||
        outputName.isEmpty ||
        outputName == '.' ||
        outputName == '..' ||
        outputName.contains('/') ||
        outputName.contains('\\') ||
        outputName.contains('\u0000')) {
      throw StateError('Artifact is not available for this output');
    }
    await _runTask(
      () => _directory.copyFrom(input, outputName),
      prepared: true,
    );
  }

  /// Holds the artifact until a native reader has actually returned. The
  /// caller may subsequently copy its result through [copyFrom].
  Future<T> runExternalTask<T>(Future<T> Function() task) async {
    if (_state != ImportArtifactState.allocated) {
      throw StateError('Artifact is not available for this task');
    }
    late T value;
    await _runTask(() async => value = await task(), prepared: false);
    if (_state != ImportArtifactState.allocated) {
      throw const ImportArtifactTaskCancelled();
    }
    return value;
  }

  /// Native code receives an opaque task capability, never an output path.
  Future<String> runNativeOutput(
    Future<String> Function(int token) task,
  ) async {
    if (_state != ImportArtifactState.allocated ||
        _directory is! ImportNativeOutputDirectory) {
      throw StateError('Artifact cannot start a native output task');
    }
    final nativeDirectory = _directory as ImportNativeOutputDirectory;
    String? result;
    await _runTask(() async {
      final capability = nativeDirectory.beginNativeOutput();
      String? nativeName;
      Object? nativeError;
      StackTrace? nativeStackTrace;
      try {
        nativeName = await task(capability.token);
      } catch (error, stackTrace) {
        nativeError = error;
        nativeStackTrace = stackTrace;
      }
      try {
        result = await nativeDirectory.finishNativeOutput(capability);
      } catch (error, stackTrace) {
        throw ImportNativeFinalizationFailure(
          finalizationError: error,
          finalizationStackTrace: stackTrace,
          nativeError: nativeError,
          nativeStackTrace: nativeStackTrace,
        );
      }
      if (nativeError != null) {
        Error.throwWithStackTrace(nativeError, nativeStackTrace!);
      }
      if (nativeName != result || result == null) {
        throw StateError('Native output could not be confirmed');
      }
    }, prepared: true);
    if (_state != ImportArtifactState.prepared) {
      throw const ImportArtifactTaskCancelled();
    }
    return result!;
  }

  Future<void> _runTask(
    Future<void> Function() task, {
    required bool prepared,
  }) async {
    _state = ImportArtifactState.writing;
    _writerMayBeActive = true;
    final write = Future<void>.sync(task);
    _write = write;
    try {
      await write;
      if (_state == ImportArtifactState.writing) {
        _state =
            prepared
                ? ImportArtifactState.prepared
                : ImportArtifactState.allocated;
      }
    } catch (_) {
      if (_state == ImportArtifactState.writing) {
        _state = ImportArtifactState.allocated;
        _writerMayBeActive = false;
        try {
          await discard();
        } catch (_) {
          // The cleanup failure remains available while the write error is
          // propagated to its caller; a later discard may retry cleanup.
        }
      }
      rethrow;
    } finally {
      _writerMayBeActive = false;
    }
  }

  /// Only a confirmed database commit may make this transition.
  void markReferenced() {
    if (_state != ImportArtifactState.prepared) {
      throw StateError('Artifact is not prepared');
    }
    _state = ImportArtifactState.referenced;
  }

  Future<void> releaseReferenced() async {
    if (_state != ImportArtifactState.referenced ||
        _directory is! ImportCommittedDirectory) {
      throw StateError('Committed artifact cannot be released');
    }
    await (_directory as ImportCommittedDirectory).releaseCommitted();
  }

  @override
  Future<void> discard() {
    if (_state == ImportArtifactState.cleaned) return Future.value();
    if (_state == ImportArtifactState.referenced) {
      throw StateError(
        'Referenced artifacts require separate deletion authorization',
      );
    }
    if (_cleanup != null) return _cleanup!;
    _state = ImportArtifactState.cleaning;
    final cleanup = _discard().catchError((Object error, StackTrace stack) {
      _lastCleanupError = error;
      _cleanup = null;
      Error.throwWithStackTrace(error, stack);
    });
    _cleanup = cleanup;
    return cleanup;
  }

  Future<void> _discard() async {
    if (_writerMayBeActive) {
      await _directory.cancelAndWait();
      try {
        await _write;
      } catch (_) {
        // Cleanup follows only after the failed writer has exited.
      }
      _writerMayBeActive = false;
    }
    await _directory.cleanup();
    _lastCleanupError = null;
    _state = ImportArtifactState.cleaned;
  }
}
