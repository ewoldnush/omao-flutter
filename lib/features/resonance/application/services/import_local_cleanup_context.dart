import 'dart:async';
import 'dart:collection';

import 'package:path/path.dart' as p;

import '../../domain/models/import_cleanup_contract.dart';
import '../../domain/repositories/import_cleanup_database.dart';
import '../../domain/services/import_signal_publication_gate.dart';
import 'import_artifact_inventory.dart';

enum ImportLocalRollbackStatus {
  notPersisted,
  rollbackConfirmed,
  notConfirmed,
  outcomeUnknown,
}

class ImportLocalRollbackResult {
  const ImportLocalRollbackResult(this.status, {this.databaseResult});
  final ImportLocalRollbackStatus status;
  final ImportCleanupDatabaseResult? databaseResult;
}

class _LocalItem {
  bool closing = false;
  int uses = 0;
  int publications = 0;
  bool queuedForEvaluation = false;
  bool evaluationClaimed = false;
  bool publicationOutcomeUnknown = false;
}

class _Use implements ImportSignalUseLease {
  _Use(this.owner, this.itemId);
  final ImportLocalCleanupContext owner;
  @override
  final String itemId;
  int publications = 0;
  bool _released = false;

  @override
  bool get isReleased => _released;

  @override
  void release() => owner._releaseUse(this);
}

class _Publication implements ImportQueuedSignalPublication {
  _Publication(this.owner, this.use);
  final ImportLocalCleanupContext owner;
  final _Use use;
  bool finished = false;
}

/// Batch-local, synchronous admission state. It records readiness for further
/// reference/ownership checks; it never authorizes or performs file deletion.
class ImportLocalCleanupContext implements ImportSignalPublicationGate {
  ImportLocalCleanupContext({
    required this.inventory,
    required this.storageIdentity,
    required this.writeCoordinatorIdentity,
    required bool Function() isCancelled,
    required bool Function() isStorageValid,
  }) : _isCancelled = isCancelled,
       _isStorageValid = isStorageValid;

  final ImportArtifactInventory inventory;
  @override
  final Object storageIdentity;
  @override
  final Object writeCoordinatorIdentity;
  final bool Function() _isCancelled;
  final bool Function() _isStorageValid;
  final Map<String, _LocalItem> _items = {};
  final Set<_Use> _uses = Set.identity();
  final Set<_Publication> _publications = Set.identity();
  final Queue<String> _ready = Queue<String>();
  final StreamController<void> _readyNotifications =
      StreamController<void>.broadcast();
  bool _batchClosing = false;
  bool _admissionSealed = false;
  bool _notificationsClosed = false;

  String get userRoot => inventory.userRoot;
  String get batchId => inventory.batchId;
  bool get batchClosing => _batchClosing;

  /// Notifications prompt consumers to drain [takeReadyForEvaluation]. The
  /// queue remains available even if no listener was attached at the time.
  Stream<void> get readyNotifications => _readyNotifications.stream;

  void registerItem(String itemId) {
    inventory.item(itemId);
    if (_batchClosing ||
        _admissionSealed ||
        _notificationsClosed ||
        _items.containsKey(itemId)) {
      throw StateError('Item cannot be registered');
    }
    _items[itemId] = _LocalItem();
  }

  _LocalItem _item(String itemId) =>
      _items[itemId] ?? (throw StateError('Unknown cleanup item'));

  bool _open(_LocalItem item) {
    if (_batchClosing ||
        _admissionSealed ||
        item.closing ||
        item.publicationOutcomeUnknown ||
        _notificationsClosed) {
      return false;
    }
    try {
      return !_isCancelled() && _isStorageValid();
    } catch (_) {
      return false;
    }
  }

  /// Call before the task's first await. A null result forbids starting it.
  ImportSignalUseLease? tryAcquireUse(String itemId) {
    final item = _item(itemId);
    if (!_open(item)) return null;
    final use = _Use(this, itemId);
    item.uses++;
    _uses.add(use);
    return use;
  }

  void _releaseUse(_Use use) {
    if (!identical(use.owner, this) || !_uses.contains(use) || use._released) {
      throw StateError('Use is not active');
    }
    if (use.publications != 0) {
      throw StateError('Publication has not finished');
    }
    final item = _item(use.itemId);
    use._released = true;
    _uses.remove(use);
    item.uses--;
    _maybeQueueEvaluation(use.itemId);
  }

  /// Synchronously closes new use/publication admission before any await.
  void beginCleanup(String itemId) {
    final item = _item(itemId);
    if (item.closing) return;
    item.closing = true;
    _prepareDatabaseState(itemId);
    _maybeQueueEvaluation(itemId);
  }

  /// Closes every registered item before any readiness notification is sent.
  void beginBatchCleanup() {
    if (_batchClosing) return;
    _batchClosing = true;
    for (final item in _items.values) {
      item.closing = true;
    }
    for (final itemId in _items.keys) {
      _prepareDatabaseState(itemId);
      _maybeQueueEvaluation(itemId);
    }
  }

  void _prepareDatabaseState(String itemId) {
    final item = inventory.item(itemId);
    switch (item.databaseState) {
      case ImportItemDatabaseState.writeStarted:
        if (item.entryId == null || item.mediaBinding == null) {
          inventory.markDatabaseOutcomeUnknown(itemId);
        } else {
          inventory.beginRollback(itemId);
        }
      case ImportItemDatabaseState.persisted:
        inventory.beginRollback(itemId);
      case ImportItemDatabaseState.outcomeUnknown:
        // An earlier unknown result is not permission to retry a deletion.
        break;
      case ImportItemDatabaseState.notPersisted:
      case ImportItemDatabaseState.rollbackPending:
      case ImportItemDatabaseState.rollbackConfirmed:
        break;
    }
  }

  bool isClosing(String itemId) => _item(itemId).closing;

  /// End admission before releasing retained handles, without treating a
  /// successful item as a request to roll it back.
  void sealNewUses() {
    _admissionSealed = true;
  }

  /// An insert may return its confirmed binding after synchronous cancellation
  /// has already closed the item. Reconcile before any rollback is requested.
  void onEntryBindingConfirmed(String itemId) {
    if (!_item(itemId).closing) return;
    _prepareDatabaseState(itemId);
    _maybeQueueEvaluation(itemId);
  }

  int activeUses(String itemId) => _item(itemId).uses;
  int pendingPublications(String itemId) => _item(itemId).publications;
  bool hasUnknownPublication(String itemId) =>
      _item(itemId).publicationOutcomeUnknown;

  @override
  ImportQueuedSignalPublication? tryQueuePublication({
    required ImportSignalUseLease use,
    required int entryId,
    required String mediaPath,
  }) {
    if (use is! _Use ||
        !identical(use.owner, this) ||
        use.isReleased ||
        !_uses.contains(use)) {
      return null;
    }
    final local = _item(use.itemId);
    final item = inventory.item(use.itemId);
    if (!_open(local) ||
        item.entryId != entryId ||
        item.mediaBinding == null ||
        p.normalize(item.mediaBinding!) != p.normalize(mediaPath)) {
      return null;
    }
    final publication = _Publication(this, use);
    _publications.add(publication);
    local.publications++;
    use.publications++;
    return publication;
  }

  @override
  bool canPublish(ImportQueuedSignalPublication publication) {
    if (publication is! _Publication ||
        !identical(publication.owner, this) ||
        publication.finished ||
        !_publications.contains(publication) ||
        publication.use.isReleased) {
      return false;
    }
    return _open(_item(publication.use.itemId));
  }

  @override
  void finishPublication(
    ImportQueuedSignalPublication publication, {
    required bool outcomeUnknown,
  }) {
    if (publication is! _Publication ||
        !identical(publication.owner, this) ||
        publication.finished ||
        !_publications.remove(publication)) {
      throw StateError('Publication is not active');
    }
    publication.finished = true;
    publication.use.publications--;
    final item = _item(publication.use.itemId);
    item.publications--;
    if (outcomeUnknown) item.publicationOutcomeUnknown = true;
    _maybeQueueEvaluation(publication.use.itemId);
  }

  void applyRollbackResult(String itemId, ImportCleanupDatabaseResult result) {
    final local = _item(itemId);
    final state = inventory.item(itemId).databaseState;
    if (!local.closing || state != ImportItemDatabaseState.rollbackPending) {
      throw StateError('Item is not waiting for rollback');
    }
    switch (result.status) {
      case ImportCleanupDatabaseStatus.rollbackConfirmed:
        inventory.confirmRollback(itemId);
      case ImportCleanupDatabaseStatus.outcomeUnknown:
        inventory.markDatabaseOutcomeUnknown(itemId);
      case ImportCleanupDatabaseStatus.notConfirmed:
        break;
    }
    _maybeQueueEvaluation(itemId);
  }

  void _maybeQueueEvaluation(String itemId) {
    final local = _item(itemId);
    final databaseState = inventory.item(itemId).databaseState;
    final databaseReady =
        databaseState == ImportItemDatabaseState.notPersisted ||
        databaseState == ImportItemDatabaseState.rollbackConfirmed;
    if (!local.closing ||
        local.uses != 0 ||
        local.publications != 0 ||
        local.publicationOutcomeUnknown ||
        !databaseReady ||
        local.queuedForEvaluation ||
        local.evaluationClaimed) {
      return;
    }
    local.queuedForEvaluation = true;
    _ready.add(itemId);
    if (!_notificationsClosed) _readyNotifications.add(null);
  }

  /// This only requests the next reference/identity evaluation. It does not
  /// establish that any file is unreferenced, owned or safe to delete.
  String? takeReadyForEvaluation() {
    if (_ready.isEmpty) return null;
    final itemId = _ready.removeFirst();
    final local = _item(itemId);
    local.queuedForEvaluation = false;
    local.evaluationClaimed = true;
    return itemId;
  }

  void retryEvaluation(String itemId) {
    final item = _item(itemId);
    if (!item.evaluationClaimed) throw StateError('Evaluation was not claimed');
    item.evaluationClaimed = false;
    _maybeQueueEvaluation(itemId);
  }

  Future<void> closeNotifications() {
    if (_uses.isNotEmpty || _publications.isNotEmpty) {
      throw StateError('Active tasks still hold this context');
    }
    if (_notificationsClosed) return Future.value();
    _notificationsClosed = true;
    return _readyNotifications.close();
  }
}

/// Coordinates an already-closed local gate with the independent step-05
/// database adapter. It performs no physical deletion or background work.
class ImportLocalRollbackCoordinator {
  ImportLocalRollbackCoordinator({
    required this.context,
    required this.database,
  }) {
    if (!identical(context.storageIdentity, database.storageIdentity) ||
        !identical(
          context.writeCoordinatorIdentity,
          database.writeCoordinatorIdentity,
        )) {
      throw ArgumentError('Cleanup context and database storage do not match');
    }
  }
  final ImportLocalCleanupContext context;
  final ImportCleanupDatabase database;
  final Map<String, Future<ImportLocalRollbackResult>> _attempts = {};

  Future<ImportLocalRollbackResult> rollbackItem(String itemId) {
    context.beginCleanup(itemId);
    final existing = _attempts[itemId];
    if (existing != null) return existing;
    final item = context.inventory.item(itemId);
    if (item.databaseState == ImportItemDatabaseState.notPersisted) {
      return Future.value(
        const ImportLocalRollbackResult(ImportLocalRollbackStatus.notPersisted),
      );
    }
    if (item.databaseState == ImportItemDatabaseState.rollbackConfirmed) {
      return Future.value(
        const ImportLocalRollbackResult(
          ImportLocalRollbackStatus.rollbackConfirmed,
        ),
      );
    }
    if (item.databaseState != ImportItemDatabaseState.rollbackPending ||
        item.entryId == null ||
        item.mediaBinding == null) {
      return Future.value(
        const ImportLocalRollbackResult(
          ImportLocalRollbackStatus.outcomeUnknown,
        ),
      );
    }
    final future = _runRollback(itemId, item.entryId!, item.mediaBinding!);
    _attempts[itemId] = future;
    return future;
  }

  Future<ImportLocalRollbackResult> _runRollback(
    String itemId,
    int entryId,
    String path,
  ) async {
    ImportCleanupDatabaseResult result;
    try {
      result = await database.rollbackItem(
        ImportCleanupBinding(entryId: entryId, mediaPath: path),
      );
    } catch (error, stack) {
      result = ImportCleanupDatabaseResult(
        status: ImportCleanupDatabaseStatus.outcomeUnknown,
        cause: error,
        stackTrace: stack,
      );
    }
    context.applyRollbackResult(itemId, result);
    if (result.status == ImportCleanupDatabaseStatus.notConfirmed) {
      _attempts.remove(itemId);
    }
    final status = switch (result.status) {
      ImportCleanupDatabaseStatus.rollbackConfirmed =>
        ImportLocalRollbackStatus.rollbackConfirmed,
      ImportCleanupDatabaseStatus.notConfirmed =>
        ImportLocalRollbackStatus.notConfirmed,
      ImportCleanupDatabaseStatus.outcomeUnknown =>
        ImportLocalRollbackStatus.outcomeUnknown,
    };
    return ImportLocalRollbackResult(status, databaseResult: result);
  }
}
