import 'dart:math';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/storage/anchored_file_system.dart';
import '../../domain/models/import_transaction_contract.dart';
import 'anchored_import_directory.dart';
import 'import_artifact_lifecycle.dart';

/// An independently allocated operation directory per artifact. This backend
/// does not switch the existing import flow; the owner must keep its storage
/// lease valid and later finish each item after its operations have exited.
class AnchoredArtifactBackend implements ImportOwnedDirectoryBackend {
  AnchoredArtifactBackend({
    required this.scope,
    required this.fileSystem,
    required this.budgetFor,
    required this.scopeValid,
  });

  final ImportStorageScope scope;
  final AnchoredFileSystem fileSystem;
  final ImportChunkBudget Function(String operationPath) budgetFor;
  final bool Function(ImportStorageScope scope) scopeValid;
  final _random = Random.secure();
  final Map<String, _Item> _items = {};
  final Set<String> _finishedItemIds = {};
  final List<AnchoredCreationFailure> _unconfirmedCreations = [];

  /// Paths in this list are diagnostic evidence, never cleanup authority.
  List<AnchoredCreationFailure> get unconfirmedCreations =>
      List.unmodifiable(_unconfirmedCreations);

  bool hasItem(String itemId) => _items.containsKey(itemId);

  void _recordUnconfirmed(AnchoredCreationFailure error) {
    if (!error.wasCreated ||
        _unconfirmedCreations.any((e) => e.path == error.path)) {
      return;
    }
    _unconfirmedCreations.add(error);
    AppLogger().warning(
      'Import artifact creation succeeded but identity is unconfirmed; preserving the entry',
    );
  }

  void _checkScope(ImportStorageScope other) {
    if (other.userRoot != scope.userRoot ||
        other.storageEpoch != scope.storageEpoch ||
        !scopeValid(scope)) {
      throw StateError('Storage scope is no longer valid');
    }
  }

  String _name(String prefix) =>
      '$prefix${List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';

  AnchoredPath _openOrCreateNamespace(AnchoredPath parent, String name) {
    try {
      return parent.openChild(name, directory: true);
    } on AnchoredFileSystemUnavailable {
      try {
        return parent.createOwnedDirectory(name);
      } on AnchoredCreationFailure catch (error) {
        if (error.wasCreated) rethrow;
        // Another owner may have created the shared namespace. This grants no
        // ownership and cannot authorize its removal.
        return parent.openChild(name, directory: true);
      }
    }
  }

  _Item _createItem() {
    final root = fileSystem.openRoot(scope.userRoot);
    AnchoredPath? imports;
    AnchoredPath? namespace;
    try {
      imports = root.openChild('imports', directory: true);
      namespace = _openOrCreateNamespace(imports, 'items');
      final item = namespace.createOwnedDirectory(_name('item_'));
      return _Item(
        root: root,
        imports: imports,
        namespace: namespace,
        directory: item,
      );
    } catch (_) {
      namespace?.close();
      imports?.close();
      root.close();
      rethrow;
    }
  }

  @override
  Future<ImportOwnedDirectory> allocate({
    required ImportStorageScope scope,
    required String itemId,
    required ImportArtifactKind kind,
  }) async {
    _checkScope(scope);
    if (itemId.isEmpty) throw ArgumentError.value(itemId, 'itemId');
    if (_finishedItemIds.contains(itemId)) {
      throw StateError('Item has already finished');
    }
    final _Item item;
    try {
      item = _items.putIfAbsent(itemId, _createItem);
    } on AnchoredCreationFailure catch (error) {
      _recordUnconfirmed(error);
      rethrow;
    }
    if (item.finished) throw StateError('Item has already finished');
    final AnchoredPath operation;
    try {
      final type = item.types.putIfAbsent(
        kind,
        () => _openOrCreateNamespace(item.directory, kind.name),
      );
      operation = type.createOwnedDirectory(_name('op_'));
    } on AnchoredCreationFailure catch (error) {
      _recordUnconfirmed(error);
      rethrow;
    }
    try {
      final handle = _OperationHandle(
        operation,
        () => item.active.remove(operation.path),
        () => scopeValid(scope),
        _recordUnconfirmed,
      );
      final directory = AnchoredImportDirectory(
        handle: handle,
        budget: budgetFor(operation.path),
      );
      item.active.add(operation.path);
      return directory;
    } catch (error, stackTrace) {
      try {
        operation.removeOwnedDirectory();
        operation.close();
      } catch (cleanupError, cleanupStackTrace) {
        // Keep the exact ownership handle for a later cleanup attempt.
        item.unclaimed.add(operation);
        AppLogger().error(
          'Import artifact cleanup is pending',
          error: cleanupError,
          stackTrace: cleanupStackTrace,
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  /// Retry cleanup of an allocated operation whose setup did not complete.
  void retryUnclaimedCleanup(String itemId) {
    final item = _items[itemId];
    if (item == null || item.finished) throw StateError('Item is unavailable');
    while (item.unclaimed.isNotEmpty) {
      final operation = item.unclaimed.last;
      operation.removeOwnedDirectory();
      operation.close();
      item.unclaimed.removeLast();
    }
  }

  /// Call after all operations exit; retained items keep committed files.
  void finishItem(String itemId, {required bool retained}) {
    final item = _items[itemId];
    if (item == null ||
        item.finished ||
        item.active.isNotEmpty ||
        item.unclaimed.isNotEmpty) {
      throw StateError('Item has unfinished operations');
    }
    if (!retained) {
      for (final entry in item.types.entries) {
        if (item.removedTypes.contains(entry.key)) continue;
        entry.value.removeOwnedDirectory();
        item.removedTypes.add(entry.key);
      }
      item.directory.removeOwnedDirectory();
    }
    item.finished = true;
    for (final type in item.types.values) {
      type.close();
    }
    item.directory.close();
    item.namespace.close();
    item.imports.close();
    item.root.close();
    _items.remove(itemId);
    _finishedItemIds.add(itemId);
  }
}

class _Item {
  _Item({
    required this.root,
    required this.imports,
    required this.namespace,
    required this.directory,
  });
  final AnchoredPath root;
  final AnchoredPath imports;
  final AnchoredPath namespace;
  final AnchoredPath directory;
  final Map<ImportArtifactKind, AnchoredPath> types = {};
  final Set<ImportArtifactKind> removedTypes = {};
  final Set<String> active = {};
  final List<AnchoredPath> unclaimed = [];
  bool finished = false;
}

class _OperationHandle
    implements
        AnchoredImportDirectoryHandle,
        AnchoredCommittedDirectoryHandle,
        AnchoredNativeDirectoryHandle {
  _OperationHandle(
    this.directory,
    this.onSettled,
    this.scopeValid,
    this.onUnconfirmed,
  );
  final AnchoredPath directory;
  final void Function() onSettled;
  final bool Function() scopeValid;
  final void Function(AnchoredCreationFailure) onUnconfirmed;
  AnchoredOwnedWriter? _writer;
  AnchoredNativeTask? _nativeTask;
  bool _unverified = false;
  bool _cleaned = false;

  @override
  String get path => directory.path;

  @override
  AnchoredNativeTask beginNativeOutput() {
    if (_writer != null ||
        _nativeTask != null ||
        _unverified ||
        _cleaned ||
        !scopeValid()) {
      throw StateError('Operation is not available for native output');
    }
    final task = directory.beginNativeTask();
    _nativeTask = task;
    task.prepareWork();
    return task;
  }

  @override
  Future<String?> finishNativeOutput(AnchoredNativeTask task) async {
    if (!identical(_nativeTask, task)) throw StateError('Wrong native task');
    if (task.retire()) {
      _nativeTask = null;
      return null;
    }
    if (!task.cleanupWork()) {
      throw StateError('Native task or work cleanup is pending');
    }
    final output = task.takeOutput();
    if (output != null) _writer = output.writer;
    if (!task.retire()) throw StateError('Native task is still active');
    _nativeTask = null;
    return output?.name;
  }

  @override
  Future<AnchoredImportFileWriter> createExclusive(String name) async {
    if (_writer != null || _unverified || _cleaned || !scopeValid()) {
      throw StateError('Operation is not writable');
    }
    try {
      final writer = directory.createOwnedFile(name);
      _writer = writer;
      return _Writer(writer, scopeValid);
    } on AnchoredCreationFailure catch (error) {
      _unverified = error.wasCreated;
      onUnconfirmed(error);
      rethrow;
    }
  }

  @override
  Future<void> cleanupOwned() async {
    if (_cleaned) return;
    if (_unverified) throw StateError('Created entry identity is unconfirmed');
    final task = _nativeTask;
    if (task != null) await finishNativeOutput(task);
    final writer = _writer;
    if (writer != null) {
      writer.removeOwnedFile();
      writer.dispose();
      _writer = null;
    }
    directory.removeOwnedDirectory();
    directory.close();
    _cleaned = true;
    onSettled();
  }

  @override
  Future<void> releaseCommitted() async {
    if (_cleaned) return;
    if (_unverified || _writer == null) {
      throw StateError('Committed file identity is unconfirmed');
    }
    _writer!.dispose();
    _writer = null;
    directory.close();
    _cleaned = true;
    onSettled();
  }
}

class _Writer implements AnchoredImportFileWriter {
  _Writer(this.writer, this.scopeValid);
  final AnchoredOwnedWriter writer;
  final bool Function() scopeValid;
  @override
  Future<void> write(List<int> bytes) async {
    if (!scopeValid()) throw StateError('Storage scope is no longer valid');
    writer.write(bytes);
  }

  @override
  Future<void> close() async => writer.close();
}
