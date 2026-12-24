import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../../../core/storage/anchored_file_system.dart';

/// A closed file whose producer disappeared or could not confirm close must
/// be retained. In particular, this error does not authorize path deletion.
class ImportWriterStateUnknown implements Exception {
  const ImportWriterStateUnknown(this.message);
  final String message;

  @override
  String toString() => 'ImportWriterStateUnknown: $message';
}

/// Preserves both the stream/write failure and a failure while closing it.
class ImportWriterCloseFailure implements Exception {
  const ImportWriterCloseFailure(this.cause, this.closeError);
  final Object cause;
  final Object closeError;

  @override
  String toString() => 'ImportWriterCloseFailure: $cause; close: $closeError';
}

/// A single exclusively created file. Synchronous native operations and their
/// handles remain in a dedicated isolate; this class never owns the input.
///
/// The caller must hold the captured user-storage lease until this object has
/// been released or its state has become unknown. A successful open is the
/// creation receipt; callers must record it before sending the first bytes.
class AsyncExclusiveImportWriter {
  AsyncExclusiveImportWriter._(this.path, this._worker);

  final String path;
  final _WriterWorker _worker;
  bool _busy = false;
  bool _closed = false;
  bool _uncertain = false;
  bool _released = false;
  bool _failed = false;

  bool get isClosed => _closed;
  bool get isStateUnknown => _uncertain || _worker.exited;

  /// Creates exactly [preferredName]; a collision is reported to the caller,
  /// which may select another name without subscribing to its source stream.
  static Future<AsyncExclusiveImportWriter> open({
    required String capturedRoot,
    required String existingParent,
    required String preferredName,
    String? nativeLibraryPathForTesting,
  }) async {
    if (!p.isAbsolute(capturedRoot) ||
        !p.isAbsolute(existingParent) ||
        p.split(capturedRoot).contains('..') ||
        p.split(existingParent).contains('..') ||
        preferredName.isEmpty ||
        preferredName == '.' ||
        preferredName == '..' ||
        p.basename(preferredName) != preferredName ||
        preferredName.contains('\u0000') ||
        preferredName.contains('/') ||
        preferredName.contains('\\')) {
      throw ArgumentError('Invalid root, parent or file name');
    }
    final root = p.normalize(capturedRoot);
    final parent = p.normalize(existingParent);
    if (parent != root && !p.isWithin(root, parent)) {
      throw ArgumentError('Parent must be within the captured root');
    }
    final worker = await _WriterWorker.start();
    try {
      await worker.call('open', [
        root,
        parent,
        preferredName,
        nativeLibraryPathForTesting,
      ]);
      return AsyncExclusiveImportWriter._(
        p.join(parent, preferredName),
        worker,
      );
    } catch (_) {
      worker.stop();
      rethrow;
    }
  }

  void _begin({bool requireOpen = true}) {
    if (_released || _busy || (requireOpen && _closed)) {
      throw StateError('Import writer is unavailable or busy');
    }
    if (_uncertain || _worker.exited) {
      _uncertain = true;
      throw const ImportWriterStateUnknown('Worker or file state is unknown');
    }
    _busy = true;
  }

  /// Subscribes once and waits for each chunk to be written before reading
  /// the next. The stream and file are closed on success and failure.
  Future<void> addStream(Stream<List<int>> input) async {
    _begin();
    final iterator = StreamIterator<List<int>>(input);
    Object? failure;
    StackTrace? failureStack;
    Object? closeError;
    try {
      while (await iterator.moveNext()) {
        await _worker.call('write', iterator.current);
      }
    } catch (error, stack) {
      failure = error;
      failureStack = stack;
    } finally {
      try {
        await iterator.cancel();
      } catch (error, stack) {
        failure ??= error;
        failureStack ??= stack;
      }
      try {
        await _closeInternal();
      } catch (error) {
        closeError = error;
      }
      _busy = false;
    }
    if (failure != null && closeError != null) {
      _failed = true;
      Error.throwWithStackTrace(
        ImportWriterCloseFailure(failure, closeError),
        failureStack!,
      );
    }
    if (failure != null) {
      _failed = true;
      Error.throwWithStackTrace(failure, failureStack!);
    }
    if (closeError != null) {
      _failed = true;
      throw closeError;
    }
  }

  Future<void> writeBytes(List<int> bytes) async {
    _begin();
    try {
      await _worker.call('write', bytes);
    } catch (_) {
      _failed = true;
      rethrow;
    } finally {
      _busy = false;
    }
  }

  Future<void> flushToDisk() async {
    _begin();
    try {
      await _worker.call('flush');
    } catch (_) {
      _failed = true;
      rethrow;
    } finally {
      _busy = false;
    }
  }

  Future<void> _closeInternal() async {
    if (_closed) return;
    try {
      await _worker.call('close');
      _closed = true;
    } catch (_) {
      _uncertain = true;
      _failed = true;
      rethrow;
    }
  }

  Future<void> close() async {
    if (_closed && !_busy && !_released) return;
    _begin(requireOpen: false);
    try {
      await _closeInternal();
    } finally {
      _busy = false;
    }
  }

  /// The caller is responsible for establishing that deletion is permitted.
  Future<void> removeOwned() async {
    _begin(requireOpen: false);
    try {
      if (!_closed) throw StateError('Close the writer before removal');
      await _worker.call('remove');
      _released = true;
      _worker.stop();
    } finally {
      _busy = false;
    }
  }

  Future<void> releaseCommitted() async {
    _begin(requireOpen: false);
    try {
      if (!_closed) throw StateError('Close the writer before release');
      if (_failed) throw StateError('Cannot commit a failed write');
      await _worker.call('release');
      _released = true;
      _worker.stop();
    } finally {
      _busy = false;
    }
  }

  /// Releases a closed handle while intentionally retaining its file. This
  /// does not assert that the write succeeded or that a database commit ran.
  Future<void> releaseRetained() async {
    _begin(requireOpen: false);
    try {
      if (!_closed) throw StateError('Close the writer before release');
      await _worker.call('release');
      _released = true;
      _worker.stop();
    } finally {
      _busy = false;
    }
  }
}

class _WriterWorker {
  _WriterWorker._(this._messages, this._exit, this._errors);
  final ReceivePort _messages;
  final ReceivePort _exit;
  final ReceivePort _errors;
  final Completer<SendPort> _ready = Completer<SendPort>();
  final Map<int, Completer<Object?>> _pending = {};
  SendPort? _commands;
  int _nextId = 0;
  bool exited = false;

  static Future<_WriterWorker> start() async {
    final worker = _WriterWorker._(ReceivePort(), ReceivePort(), ReceivePort());
    worker._messages.listen(worker._onMessage);
    worker._exit.listen((_) => worker._onExit());
    worker._errors.listen((_) => worker._onExit());
    try {
      await Isolate.spawn<SendPort>(
        _writerWorkerMain,
        worker._messages.sendPort,
        onExit: worker._exit.sendPort,
        onError: worker._errors.sendPort,
        errorsAreFatal: true,
      );
      worker._commands = await worker._ready.future;
      return worker;
    } catch (_) {
      worker.stop();
      rethrow;
    }
  }

  void _onMessage(Object? message) {
    if (message is SendPort) {
      if (!_ready.isCompleted) _ready.complete(message);
      return;
    }
    if (message is! List || message.length != 3 || message[0] is! int) return;
    final pending = _pending.remove(message[0]);
    if (pending == null) return;
    if (message[1] == true) {
      pending.complete(message[2]);
    } else {
      final payload = message[2];
      if (payload is List && payload.length == 4 && payload[0] == 'create') {
        final index = payload[2] as int;
        pending.completeError(
          ExclusiveFileCreationFailure(
            path: payload[1] as String,
            reason: ExclusiveFileCreationReason.values[index],
            errorCode: payload[3] as int,
          ),
        );
      } else if (payload is List && payload.length == 4 && payload[0] == 'fs') {
        pending.completeError(
          FileSystemException(
            payload[1] as String,
            payload[2] as String?,
            OSError('native', payload[3] as int),
          ),
        );
      } else {
        pending.completeError(StateError('Import worker: $payload'));
      }
    }
  }

  void _onExit() {
    if (exited) return;
    exited = true;
    const error = ImportWriterStateUnknown('Worker exited before confirmation');
    if (!_ready.isCompleted) _ready.completeError(error);
    for (final pending in _pending.values) {
      if (!pending.isCompleted) pending.completeError(error);
    }
    _pending.clear();
    _messages.close();
    _exit.close();
    _errors.close();
  }

  Future<Object?> call(String operation, [Object? payload]) {
    if (exited || _commands == null) {
      return Future.error(
        const ImportWriterStateUnknown('Worker is unavailable'),
      );
    }
    final id = ++_nextId;
    final result = Completer<Object?>();
    _pending[id] = result;
    _commands!.send([id, operation, payload]);
    return result.future;
  }

  void stop() {
    _commands?.send([0, 'stop', null]);
    _messages.close();
    _exit.close();
    _errors.close();
  }
}

void _writerWorkerMain(SendPort response) {
  final commands = ReceivePort();
  response.send(commands.sendPort);
  AnchoredOwnedWriter? writer;
  var removed = false;
  commands.listen((Object? message) {
    if (message is! List || message.length != 3) return;
    final id = message[0] as int;
    final operation = message[1] as String;
    if (operation == 'stop') {
      commands.close();
      return;
    }
    try {
      switch (operation) {
        case 'open':
          final args = message[2] as List;
          final root = args[0] as String;
          final parent = args[1] as String;
          final name = args[2] as String;
          final libraryPath = args[3] as String?;
          final fs =
              libraryPath == null
                  ? AnchoredFileSystem()
                  : AnchoredFileSystem(
                    library: DynamicLibrary.open(libraryPath),
                    allocator: DynamicLibrary.process(),
                  );
          var current = fs.openRoot(root);
          try {
            if (parent != root) {
              for (final part in p.split(p.relative(parent, from: root))) {
                final next = current.openChild(part, directory: true);
                current.close();
                current = next;
              }
            }
            writer = current.createExclusiveFile(name);
          } finally {
            current.close();
          }
        case 'write':
          writer!.writeWithSystemError((message[2] as List).cast<int>());
        case 'flush':
          writer!.flushToDisk();
        case 'close':
          writer!.closeWithSystemError();
        case 'remove':
          if (!removed) {
            writer!.removeOwnedFile();
            removed = true;
          }
          writer!.disposeConfirmed();
          writer = null;
        case 'release':
          if (removed) throw StateError('Removed file cannot be committed');
          writer!.disposeConfirmed();
          writer = null;
        default:
          throw StateError('Unknown import writer operation');
      }
      response.send([id, true, null]);
    } on ExclusiveFileCreationFailure catch (error) {
      response.send([
        id,
        false,
        ['create', error.path, error.reason.index, error.errorCode],
      ]);
    } on FileSystemException catch (error) {
      response.send([
        id,
        false,
        ['fs', error.message, error.path, error.osError?.errorCode ?? 0],
      ]);
    } catch (error) {
      response.send([id, false, error.toString()]);
    }
  });
}
