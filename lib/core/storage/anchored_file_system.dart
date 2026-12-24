import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

typedef _ClaimRootNative = Int32 Function(Pointer<Uint8>);
typedef _ClaimRootDart = int Function(Pointer<Uint8>);
typedef _OpenRootNative = Pointer<Void> Function(Pointer<Uint8>);
typedef _OpenRootDart = Pointer<Void> Function(Pointer<Uint8>);
typedef _OpenChildNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, Int32);
typedef _OpenChildDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _AnchorIntNative = Int32 Function(Pointer<Void>);
typedef _AnchorIntDart = int Function(Pointer<Void>);
typedef _AnchorLongNative = Int64 Function(Pointer<Void>);
typedef _AnchorLongDart = int Function(Pointer<Void>);
typedef _CloseNative = Void Function(Pointer<Void>);
typedef _CloseDart = void Function(Pointer<Void>);
typedef _MallocNative = Pointer<Void> Function(IntPtr);
typedef _MallocDart = Pointer<Void> Function(int);
typedef _CreateNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, Pointer<Int32>);
typedef _CreateDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, Pointer<Int32>);
typedef _CreateExclusiveNative =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Uint8>,
      Pointer<Int32>,
      Pointer<Int32>,
    );
typedef _CreateExclusiveDart =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Uint8>,
      Pointer<Int32>,
      Pointer<Int32>,
    );
typedef _FlushNative = Int32 Function(Pointer<Void>, Pointer<Int32>);
typedef _FlushDart = int Function(Pointer<Void>, Pointer<Int32>);
typedef _WriteNative = Int32 Function(Pointer<Void>, Pointer<Uint8>, Uint32);
typedef _WriteDart = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _WriteWithErrorNative =
    Int32 Function(Pointer<Void>, Pointer<Uint8>, Uint32, Pointer<Int32>);
typedef _WriteWithErrorDart =
    int Function(Pointer<Void>, Pointer<Uint8>, int, Pointer<Int32>);
typedef _ReaderOpenNative = Pointer<Void> Function(Pointer<Void>);
typedef _ReaderOpenDart = Pointer<Void> Function(Pointer<Void>);
typedef _ReaderNextNative =
    Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Uint8>, Uint32);
typedef _ReaderNextDart =
    int Function(Pointer<Void>, Pointer<Void>, Pointer<Uint8>, int);
typedef _MatchNative =
    Int32 Function(Pointer<Void>, Pointer<Uint8>, Pointer<Uint8>, Uint32);
typedef _MatchDart =
    int Function(Pointer<Void>, Pointer<Uint8>, Pointer<Uint8>, int);
typedef _TokenIntNative = Int32 Function(Int64);
typedef _TokenIntDart = int Function(int);
typedef _TokenNameNative = Int32 Function(Int64, Pointer<Uint8>, Uint32);
typedef _TokenNameDart = int Function(int, Pointer<Uint8>, int);
typedef _TokenPointerNative = Pointer<Void> Function(Int64);
typedef _TokenPointerDart = Pointer<Void> Function(int);

/// Low-level handle operations. The caller supplies a trusted user root and
/// must hold the appropriate storage lease while any anchor is open.
class AnchoredFileSystem {
  AnchoredFileSystem({DynamicLibrary? library, DynamicLibrary? allocator})
    : _library = library ?? _openLibrary(),
      _allocator = allocator ?? _openAllocator();

  final DynamicLibrary _library;
  final DynamicLibrary _allocator;

  static DynamicLibrary _openLibrary() {
    if (Platform.isAndroid) return DynamicLibrary.open('libomao_import_fs.so');
    if (Platform.isIOS) return DynamicLibrary.process();
    throw UnsupportedError('Anchored filesystem is unavailable');
  }

  static DynamicLibrary _openAllocator() => Platform.isAndroid
      ? DynamicLibrary.open('libc.so')
      : DynamicLibrary.process();

  late final _claimRoot = _library
      .lookupFunction<_ClaimRootNative, _ClaimRootDart>('omao_fs_claim_user_root');
  late final _openRoot = _library
      .lookupFunction<_OpenRootNative, _OpenRootDart>('omao_fs_open_root');
  late final _openChild = _library
      .lookupFunction<_OpenChildNative, _OpenChildDart>('omao_fs_open_child');
  late final _check = _library.lookupFunction<_AnchorIntNative, _AnchorIntDart>(
    'omao_fs_revalidate',
  );
  late final _device = _library
      .lookupFunction<_AnchorLongNative, _AnchorLongDart>('omao_fs_device');
  late final _inode = _library
      .lookupFunction<_AnchorLongNative, _AnchorLongDart>('omao_fs_inode');
  late final _parentInode = _library
      .lookupFunction<_AnchorLongNative, _AnchorLongDart>(
        'omao_fs_parent_inode',
      );
  late final _close = _library.lookupFunction<_CloseNative, _CloseDart>(
    'omao_fs_close',
  );
  late final _mkdir = _library.lookupFunction<_CreateNative, _CreateDart>(
    'omao_fs_mkdir_owned',
  );
  late final _createFile = _library.lookupFunction<_CreateNative, _CreateDart>(
    'omao_fs_create_owned_file',
  );
  late final _createExclusiveFile = _library
      .lookupFunction<_CreateExclusiveNative, _CreateExclusiveDart>(
        'omao_fs_create_exclusive_file_in_existing_directory',
      );
  late final _removeDirectory = _library
      .lookupFunction<_AnchorIntNative, _AnchorIntDart>(
        'omao_fs_remove_owned_directory',
      );
  late final _writerWrite = _library.lookupFunction<_WriteNative, _WriteDart>(
    'omao_fs_writer_write',
  );
  late final _writerWriteWithError = _library
      .lookupFunction<_WriteWithErrorNative, _WriteWithErrorDart>(
        'omao_fs_writer_write_with_error',
      );
  late final _writerClose = _library
      .lookupFunction<_AnchorIntNative, _AnchorIntDart>('omao_fs_writer_close');
  late final _writerFlush = _library.lookupFunction<_FlushNative, _FlushDart>(
    'omao_fs_writer_flush',
  );
  late final _writerCloseWithError = _library
      .lookupFunction<_FlushNative, _FlushDart>(
        'omao_fs_writer_close_with_error',
      );
  late final _writerRemove = _library
      .lookupFunction<_AnchorIntNative, _AnchorIntDart>(
        'omao_fs_writer_remove',
      );
  late final _writerFree = _library.lookupFunction<_CloseNative, _CloseDart>(
    'omao_fs_writer_free',
  );
  late final _writerFreeConfirmed = _library
      .lookupFunction<_AnchorIntNative, _AnchorIntDart>(
        'omao_fs_writer_free_confirmed',
      );
  late final _readerOpen = _library
      .lookupFunction<_ReaderOpenNative, _ReaderOpenDart>(
        'omao_fs_reader_open',
      );
  late final _readerNext = _library
      .lookupFunction<_ReaderNextNative, _ReaderNextDart>(
        'omao_fs_reader_next',
      );
  late final _readerClose = _library.lookupFunction<_CloseNative, _CloseDart>(
    'omao_fs_reader_close',
  );
  late final _match = _library.lookupFunction<_MatchNative, _MatchDart>(
    'omao_fs_match_name',
  );
  late final _taskBegin = _library
      .lookupFunction<_AnchorLongNative, _AnchorLongDart>('omao_fs_task_begin');
  late final _taskEnd = _library.lookupFunction<_TokenIntNative, _TokenIntDart>(
    'omao_fs_task_end',
  );
  late final _taskPrepareWork = _library
      .lookupFunction<_TokenIntNative, _TokenIntDart>(
        'omao_fs_task_prepare_work',
      );
  late final _taskCleanupWork = _library
      .lookupFunction<_TokenIntNative, _TokenIntDart>(
        'omao_fs_task_cleanup_work',
      );
  late final _taskOutputStatus = _library
      .lookupFunction<_TokenIntNative, _TokenIntDart>(
        'omao_fs_task_output_status',
      );
  late final _taskOutputName = _library
      .lookupFunction<_TokenNameNative, _TokenNameDart>(
        'omao_fs_task_output_name',
      );
  late final _taskTakeOutput = _library
      .lookupFunction<_TokenPointerNative, _TokenPointerDart>(
        'omao_fs_task_take_output',
      );
  late final _malloc = _allocator.lookupFunction<_MallocNative, _MallocDart>(
    'malloc',
  );
  late final _free = _allocator.lookupFunction<_CloseNative, _CloseDart>(
    'free',
  );

  T _withUtf8<T>(String text, T Function(Pointer<Uint8>) action) {
    if (text.contains('\u0000')) throw ArgumentError('NUL in path');
    final bytes = utf8.encode(text);
    final memory = _malloc(bytes.length + 1).cast<Uint8>();
    if (memory == nullptr) throw StateError('Native allocation failed');
    try {
      memory.asTypedList(bytes.length + 1)
        ..setRange(0, bytes.length, bytes)
        ..[bytes.length] = 0;
      return action(memory);
    } finally {
      _free(memory.cast<Void>());
    }
  }

  /// Claims the process-lifetime initialization opportunity, not a lock.
  /// Returns 1 for a first attempt, 2 for a repeat and 0 when unavailable.
  int claimUserRoot(String absolutePath) {
    if (!p.isAbsolute(absolutePath) || p.normalize(absolutePath) != absolutePath) {
      return 0;
    }
    return _withUtf8(absolutePath, _claimRoot);
  }

  AnchoredPath openRoot(String absolutePath) {
    if (!p.isAbsolute(absolutePath) || p.split(absolutePath).contains('..')) {
      throw const AnchoredFileSystemUnavailable();
    }
    final pointer = _withUtf8(absolutePath, _openRoot);
    if (pointer == nullptr) throw const AnchoredFileSystemUnavailable();
    return AnchoredPath._(this, pointer, absolutePath);
  }
}

class AnchoredFileSystemUnavailable implements Exception {
  const AnchoredFileSystemUnavailable();
}

class AnchoredPath {
  AnchoredPath._(this._system, this._pointer, this.path);

  final AnchoredFileSystem _system;
  Pointer<Void> _pointer;
  final String path;

  Pointer<Void> get _openPointer {
    if (_pointer == nullptr) throw StateError('Anchor is closed');
    return _pointer;
  }

  AnchoredPath openChild(String actualName, {required bool directory}) {
    final parent = _openPointer;
    final result = _system._withUtf8(
      actualName,
      (name) => _system._openChild(parent, name, directory ? 1 : 0),
    );
    if (result == nullptr) throw const AnchoredFileSystemUnavailable();
    return AnchoredPath._(_system, result, p.join(path, actualName));
  }

  /// Reports separately when an entry was created but could not be anchored.
  AnchoredPath createOwnedDirectory(String actualName) {
    final pointer = _create(actualName, _system._mkdir);
    return AnchoredPath._(_system, pointer, p.join(path, actualName));
  }

  AnchoredOwnedWriter createOwnedFile(String actualName) =>
      AnchoredOwnedWriter._(_system, _create(actualName, _system._createFile));

  /// Creates one file without replacing an existing entry. This method is
  /// synchronous; callers doing I/O must run it on an appropriate worker.
  AnchoredOwnedWriter createExclusiveFile(String actualName) {
    final result = _system._malloc(sizeOf<Int32>() * 2).cast<Int32>();
    if (result == nullptr) throw StateError('Native allocation failed');
    result[0] = 3;
    result[1] = 0;
    try {
      final writer = _system._withUtf8(
        actualName,
        (name) => _system._createExclusiveFile(
          _openPointer,
          name,
          result,
          result + 1,
        ),
      );
      if (writer != nullptr && result[0] == 1) {
        return AnchoredOwnedWriter._(_system, writer);
      }
      final reason = switch (result[0]) {
        2 => ExclusiveFileCreationReason.conflict,
        4 => ExclusiveFileCreationReason.createdButUnconfirmed,
        _ => ExclusiveFileCreationReason.error,
      };
      throw ExclusiveFileCreationFailure(
        path: p.join(path, actualName),
        reason: reason,
        errorCode: result[1],
      );
    } finally {
      _system._free(result.cast<Void>());
    }
  }

  Pointer<Void> _create(String name, _CreateDart create) {
    final flag = _system._malloc(sizeOf<Int32>()).cast<Int32>();
    if (flag == nullptr) throw StateError('Native allocation failed');
    flag.value = 0;
    try {
      final result = _system._withUtf8(
        name,
        (nativeName) => create(_openPointer, nativeName, flag),
      );
      if (result == nullptr) {
        throw AnchoredCreationFailure(
          path: p.join(path, name),
          wasCreated: flag.value == 1,
        );
      }
      return result;
    } finally {
      _system._free(flag.cast<Void>());
    }
  }

  void removeOwnedDirectory() {
    if (_system._removeDirectory(_openPointer) != 1) {
      throw const AnchoredFileSystemUnavailable();
    }
  }

  bool revalidate() => _system._check(_openPointer) == 1;
  int get device => _system._device(_openPointer);
  int get inode => _system._inode(_openPointer);
  int get parentInode => _system._parentInode(_openPointer);

  AnchoredDirectoryCursor readDirectory() {
    final reader = _system._readerOpen(_openPointer);
    if (reader == nullptr) throw const AnchoredFileSystemUnavailable();
    return AnchoredDirectoryCursor._(this, reader);
  }

  /// Creates a process-owned native task capability for this owned directory.
  AnchoredNativeTask beginNativeTask() {
    final token = _system._taskBegin(_openPointer);
    if (token == 0) throw const AnchoredFileSystemUnavailable();
    return AnchoredNativeTask._(_system, token);
  }

  /// Resolves filename equality on the actual filesystem, not by case folding
  /// or Unicode normalization. Ambiguous hard-link aliases fail closed.
  String? matchFileName(String requested) {
    const capacity = 4096;
    final buffer = _system._malloc(capacity).cast<Uint8>();
    if (buffer == nullptr) throw StateError('Native allocation failed');
    try {
      final code = _system._withUtf8(
        requested,
        (name) => _system._match(_openPointer, name, buffer, capacity),
      );
      if (code == 2) return null;
      if (code != 1) throw const AnchoredFileSystemUnavailable();
      final bytes = buffer.asTypedList(capacity);
      final end = bytes.indexOf(0);
      if (end < 0) throw const AnchoredFileSystemUnavailable();
      return utf8.decode(bytes.sublist(0, end), allowMalformed: false);
    } finally {
      _system._free(buffer.cast<Void>());
    }
  }

  void close() {
    if (_pointer == nullptr) return;
    final previous = _pointer;
    _pointer = nullptr;
    _system._close(previous);
  }
}

class AnchoredNativeTask {
  AnchoredNativeTask._(this._system, this._token);
  final AnchoredFileSystem _system;
  final int _token;
  bool _retired = false;
  bool _retirementRequested = false;
  AnchoredNativeOutput? _output;

  int get token {
    if (_retired) throw StateError('Native task is retired');
    return _token;
  }

  void prepareWork() {
    if (_retired ||
        _retirementRequested ||
        _system._taskPrepareWork(_token) != 1) {
      throw const AnchoredFileSystemUnavailable();
    }
  }

  /// Work is cleaned only after retirement was requested and every borrower
  /// exited. A false result preserves the task and can be retried.
  bool cleanupWork() {
    if (_retired || !_retirementRequested) return false;
    return _system._taskCleanupWork(_token) == 1;
  }

  AnchoredNativeOutput? takeOutput() {
    if (_retired || !_retirementRequested) {
      throw StateError('Task is not retiring');
    }
    if (_output != null) return _output;
    final status = _system._taskOutputStatus(_token);
    if (status == 1) return null;
    if (status != 2) throw const AnchoredFileSystemUnavailable();
    const capacity = 4096;
    final buffer = _system._malloc(capacity).cast<Uint8>();
    if (buffer == nullptr) throw StateError('Native allocation failed');
    try {
      if (_system._taskOutputName(_token, buffer, capacity) != 1) {
        throw const AnchoredFileSystemUnavailable();
      }
      final bytes = buffer.asTypedList(capacity);
      final end = bytes.indexOf(0);
      if (end < 0) throw const AnchoredFileSystemUnavailable();
      final name = utf8.decode(bytes.sublist(0, end), allowMalformed: false);
      final pointer = _system._taskTakeOutput(_token);
      if (pointer == nullptr) throw const AnchoredFileSystemUnavailable();
      return _output = AnchoredNativeOutput._(
        name,
        AnchoredOwnedWriter._(_system, pointer, alreadyClosed: true),
      );
    } finally {
      _system._free(buffer.cast<Void>());
    }
  }

  /// Refuses new native borrowers immediately. Returns false until all
  /// existing native borrowers have released their descriptors.
  bool retire() {
    if (_retired) return true;
    _retirementRequested = true;
    if (_system._taskEnd(_token) != 1) return false;
    _retired = true;
    return true;
  }
}

class AnchoredNativeOutput {
  AnchoredNativeOutput._(this.name, this.writer);
  final String name;
  final AnchoredOwnedWriter writer;
}

enum AnchoredEntryType { file, directory, unsupported }

class AnchoredDirectoryEntry {
  const AnchoredDirectoryEntry(this.name, this.type);
  final String name;
  final AnchoredEntryType type;
}

class AnchoredDirectoryCursor {
  AnchoredDirectoryCursor._(this._directory, this._pointer);
  final AnchoredPath _directory;
  Pointer<Void> _pointer;

  AnchoredDirectoryEntry? next() {
    if (_pointer == nullptr) throw StateError('Directory cursor is closed');
    final system = _directory._system;
    const capacity = 4096;
    final buffer = system._malloc(capacity).cast<Uint8>();
    if (buffer == nullptr) throw StateError('Native allocation failed');
    try {
      final code = system._readerNext(
        _directory._openPointer,
        _pointer,
        buffer,
        capacity,
      );
      if (code == 4) return null;
      if (code < 1 || code > 3) throw const AnchoredFileSystemUnavailable();
      final bytes = buffer.asTypedList(capacity);
      final end = bytes.indexOf(0);
      if (end < 0) throw const AnchoredFileSystemUnavailable();
      final name = utf8.decode(bytes.sublist(0, end), allowMalformed: false);
      return AnchoredDirectoryEntry(name, AnchoredEntryType.values[code - 1]);
    } finally {
      system._free(buffer.cast<Void>());
    }
  }

  void close() {
    if (_pointer == nullptr) return;
    final previous = _pointer;
    _pointer = nullptr;
    _directory._system._readerClose(previous);
  }
}

class AnchoredCreationFailure implements Exception {
  const AnchoredCreationFailure({required this.path, required this.wasCreated});
  final String path;
  final bool wasCreated;
}

enum ExclusiveFileCreationReason { conflict, error, createdButUnconfirmed }

class ExclusiveFileCreationFailure implements Exception {
  const ExclusiveFileCreationFailure({
    required this.path,
    required this.reason,
    required this.errorCode,
  });
  final String path;
  final ExclusiveFileCreationReason reason;
  final int errorCode;
}

class AnchoredOwnedWriter {
  AnchoredOwnedWriter._(
    this._system,
    this._pointer, {
    bool alreadyClosed = false,
  }) : _closed = alreadyClosed;
  final AnchoredFileSystem _system;
  Pointer<Void> _pointer;
  bool _closed;

  Pointer<Void> get _openPointer {
    if (_pointer == nullptr) throw StateError('Writer is disposed');
    return _pointer;
  }

  void write(List<int> bytes) => _write(bytes, reportSystemError: false);

  void writeWithSystemError(List<int> bytes) =>
      _write(bytes, reportSystemError: true);

  void _write(List<int> bytes, {required bool reportSystemError}) {
    if (_closed) throw StateError('Writer is closed');
    if (bytes.length > 0xffffffff) {
      throw RangeError('Chunk exceeds native range');
    }
    if (bytes.isEmpty) return;
    if (bytes is! Uint8List) {
      for (final byte in bytes) {
        if (byte < 0 || byte > 255) throw RangeError('Invalid byte');
      }
    }
    final memory = _system._malloc(bytes.length).cast<Uint8>();
    if (memory == nullptr) throw StateError('Native allocation failed');
    try {
      memory.asTypedList(bytes.length).setAll(0, bytes);
      if (!reportSystemError) {
        if (_system._writerWrite(_openPointer, memory, bytes.length) != 1) {
          throw const AnchoredFileSystemUnavailable();
        }
      } else {
        final error = _system._malloc(sizeOf<Int32>()).cast<Int32>();
        if (error == nullptr) throw StateError('Native allocation failed');
        try {
          error.value = 0;
          if (_system._writerWriteWithError(
                _openPointer,
                memory,
                bytes.length,
                error,
              ) !=
              1) {
            throw FileSystemException(
              'Failed to write owned file',
              null,
              OSError('write', error.value),
            );
          }
        } finally {
          _system._free(error.cast<Void>());
        }
      }
    } finally {
      _system._free(memory.cast<Void>());
    }
  }

  void close() {
    if (_closed) return;
    if (_system._writerClose(_openPointer) != 1) {
      throw const AnchoredFileSystemUnavailable();
    }
    _closed = true;
  }

  void closeWithSystemError() {
    if (_closed) return;
    final error = _system._malloc(sizeOf<Int32>()).cast<Int32>();
    if (error == nullptr) throw StateError('Native allocation failed');
    try {
      error.value = 0;
      if (_system._writerCloseWithError(_openPointer, error) != 1) {
        throw FileSystemException(
          'Failed to close owned file',
          null,
          OSError('close', error.value),
        );
      }
      _closed = true;
    } finally {
      _system._free(error.cast<Void>());
    }
  }

  void flushToDisk() {
    if (_closed) throw StateError('Writer is closed');
    final error = _system._malloc(sizeOf<Int32>()).cast<Int32>();
    if (error == nullptr) throw StateError('Native allocation failed');
    try {
      error.value = 0;
      if (_system._writerFlush(_openPointer, error) != 1) {
        throw FileSystemException(
          'Failed to flush owned file',
          null,
          OSError('fsync', error.value),
        );
      }
    } finally {
      _system._free(error.cast<Void>());
    }
  }

  void removeOwnedFile() {
    if (!_closed || _system._writerRemove(_openPointer) != 1) {
      throw const AnchoredFileSystemUnavailable();
    }
  }

  void dispose() {
    if (_pointer == nullptr) return;
    if (!_closed) throw StateError('Close the writer before disposing');
    final previous = _pointer;
    _pointer = nullptr;
    _system._writerFree(previous);
  }

  void disposeConfirmed() {
    if (_pointer == nullptr) return;
    if (!_closed) throw StateError('Close the writer before disposing');
    if (_system._writerFreeConfirmed(_pointer) != 1) {
      throw const AnchoredFileSystemUnavailable();
    }
    _pointer = nullptr;
  }
}
