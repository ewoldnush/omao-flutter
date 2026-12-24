import 'package:path/path.dart' as p;

/// These records describe observations made by the caller. Neither a path nor
/// an inventory entry is a file identity or authorization to delete a file.
enum ImportArtifactOwnership { owned, candidate }

enum ImportArtifactOrigin { exclusiveCreate, verifiedMove, unconfirmed }

enum ImportArtifactWriteState { writing, finished, unknown }

enum ImportArtifactReferenceState { unknown, unreferenced, referenced }

enum ImportItemDatabaseState {
  notPersisted,
  writeStarted,
  persisted,
  rollbackPending,
  rollbackConfirmed,
  outcomeUnknown,
}

String _absolutePath(String value, String label) {
  if (!p.isAbsolute(value) ||
      value.contains('\u0000') ||
      p.split(value).contains('..')) {
    throw ArgumentError.value(value, label, 'Expected a safe absolute path');
  }
  return p.normalize(value);
}

String _insideRoot(String root, String value) {
  final path = _absolutePath(value, 'path');
  if (!p.isWithin(root, path)) {
    throw ArgumentError.value(value, 'path', 'Expected a file under imports');
  }
  return path;
}

String _requiredId(String value, String label) {
  if (value.trim().isEmpty) throw ArgumentError.value(value, label);
  return value;
}

/// One synchronous owner for all participating batches in the business
/// isolate. Worker isolates must request reservations through this owner.
/// Reservation prevents cooperating writers from choosing the same exact
/// normalized path; it does not protect against aliases or external writers.
class ImportTargetOccupancy {
  ImportTargetOccupancy._();

  static final ImportTargetOccupancy instance = ImportTargetOccupancy._();
  final Map<String, Map<String, ImportTargetReservation>> _roots = {};

  ImportTargetReservation? tryReserve({
    required String importsRoot,
    required String targetPath,
  }) {
    final root = _absolutePath(importsRoot, 'importsRoot');
    final target = _insideRoot(root, targetPath);
    final targets = _roots.putIfAbsent(root, () => {});
    if (targets.containsKey(target)) return null;
    final reservation = ImportTargetReservation._(this, root, target);
    targets[target] = reservation;
    return reservation;
  }

  void _release(ImportTargetReservation reservation) {
    final targets = _roots[reservation.importsRoot];
    if (!identical(targets?[reservation.path], reservation)) {
      throw StateError('Target reservation is no longer current');
    }
    targets!.remove(reservation.path);
    if (targets.isEmpty) _roots.remove(reservation.importsRoot);
  }
}

/// A reservation is only a process-local coordination token, not ownership.
class ImportTargetReservation {
  ImportTargetReservation._(this._owner, this.importsRoot, this.path);

  final ImportTargetOccupancy _owner;
  final String importsRoot;
  final String path;
  bool _released = false;
  bool _writing = false;
  bool _cleaning = false;
  bool _uncertain = false;
  bool _cleanupPending = false;
  int _uses = 0;

  bool get isReleased => _released;
  bool get isWriting => _writing;
  bool get isCleaning => _cleaning;
  bool get isUncertain => _uncertain;
  bool get isCleanupPending => _cleanupPending;
  int get activeUses => _uses;

  void _checkActive() {
    if (_released) throw StateError('Target reservation has been released');
  }

  void beginWrite() {
    _checkActive();
    if (_writing || _cleaning || _uncertain || _cleanupPending || _uses != 0) {
      throw StateError('Target is busy or its state is unknown');
    }
    _writing = true;
  }

  /// [confirmed] means the actual writer has exited, not merely that a
  /// cancellation request or timeout completed.
  void finishWrite({required bool confirmed}) {
    _checkActive();
    if (!_writing) throw StateError('Target is not being written');
    _writing = false;
    if (!confirmed) _uncertain = true;
  }

  void beginCleanup() {
    _checkActive();
    if (_writing || _cleaning || _uncertain || _uses != 0) {
      throw StateError('Target cannot enter cleanup');
    }
    _cleanupPending = false;
    _cleaning = true;
  }

  /// Keep the target reserved while waiting for writers or readers to exit.
  void deferCleanup() {
    _checkActive();
    if (_cleaning) throw StateError('Cleanup is already active');
    _cleanupPending = true;
  }

  /// Only cancel a deferred cleanup after the caller decided to retain it.
  void retainInsteadOfCleanup() {
    _checkActive();
    if (!_cleanupPending) throw StateError('No deferred cleanup');
    _cleanupPending = false;
  }

  void _beginUse() {
    _checkActive();
    if (_cleaning || _cleanupPending || _uncertain) {
      throw StateError('Target is closed to new use');
    }
    _uses++;
  }

  void _finishUse() {
    _checkActive();
    if (_uses == 0) throw StateError('No active target use');
    _uses--;
  }

  void finishCleanup({required bool confirmed}) {
    _checkActive();
    if (!_cleaning) throw StateError('Target is not being cleaned');
    _cleaning = false;
    if (!confirmed) _uncertain = true;
  }

  /// Call only after the previously uncertain operation actually exits.
  void confirmOperationExited() {
    _checkActive();
    if (!_uncertain || _writing || _cleaning) {
      throw StateError('No unresolved operation');
    }
    _uncertain = false;
  }

  void release() {
    _checkActive();
    if (_writing || _cleaning || _uncertain || _cleanupPending || _uses != 0) {
      throw StateError('Cannot release a busy or uncertain target');
    }
    _owner._release(this);
    _released = true;
  }
}

/// Immutable view for diagnostics and later coordination. Fields do not grant
/// permission to unlink a file or to alter a database record.
class ImportArtifactSnapshot {
  ImportArtifactSnapshot._(ImportArtifactRecord record)
    : itemId = record.itemId,
      path = record.path,
      previousPaths = List.unmodifiable(record._previousPaths),
      ownership = record.ownership,
      origin = record.origin,
      writeState = record.writeState,
      referenceState = record.referenceState,
      activeUses = record.activeUses,
      handedOff = record.handedOff,
      uncertaintyReason = record.uncertaintyReason;

  final String itemId;
  final String path;
  final List<String> previousPaths;
  final ImportArtifactOwnership ownership;
  final ImportArtifactOrigin origin;
  final ImportArtifactWriteState writeState;
  final ImportArtifactReferenceState referenceState;
  final int activeUses;
  final bool handedOff;
  final String? uncertaintyReason;
}

class ImportArtifactRecord {
  ImportArtifactRecord._({
    required this.itemId,
    required String path,
    required ImportArtifactOwnership ownership,
    required ImportArtifactOrigin origin,
    required ImportArtifactWriteState writeState,
    ImportTargetReservation? reservation,
    String? uncertaintyReason,
  }) : _path = path,
       _ownership = ownership,
       _origin = origin,
       _writeState = writeState,
       _reservation = reservation,
       _uncertaintyReason = uncertaintyReason;

  final String itemId;
  final List<String> _previousPaths = [];
  String _path;
  ImportArtifactOwnership _ownership;
  ImportArtifactOrigin _origin;
  ImportArtifactWriteState _writeState;
  ImportArtifactReferenceState _referenceState =
      ImportArtifactReferenceState.unknown;
  int _activeUses = 0;
  bool _handedOff = false;
  String? _uncertaintyReason;
  ImportTargetReservation? _reservation;

  String get path => _path;
  ImportArtifactOwnership get ownership => _ownership;
  ImportArtifactOrigin get origin => _origin;
  ImportArtifactWriteState get writeState => _writeState;
  ImportArtifactReferenceState get referenceState => _referenceState;
  int get activeUses => _activeUses;
  bool get handedOff => _handedOff;
  String? get uncertaintyReason => _uncertaintyReason;
  ImportArtifactSnapshot get snapshot => ImportArtifactSnapshot._(this);
}

class ImportItemRecord {
  ImportItemRecord._(this.itemId);
  final String itemId;
  ImportItemDatabaseState _databaseState = ImportItemDatabaseState.notPersisted;
  int? _entryId;
  String? _mediaBinding;

  ImportItemDatabaseState get databaseState => _databaseState;
  int? get entryId => _entryId;
  String? get mediaBinding => _mediaBinding;
}

/// Batch-local observation ledger; all methods are synchronous and no method
/// performs filesystem or database operations.
class ImportArtifactInventory {
  ImportArtifactInventory({
    required String userRoot,
    required String importsRoot,
    required String batchId,
  }) : userRoot = _absolutePath(userRoot, 'userRoot'),
       importsRoot = _absolutePath(importsRoot, 'importsRoot'),
       batchId = _requiredId(batchId, 'batchId') {
    if (!p.isWithin(this.userRoot, this.importsRoot)) {
      throw ArgumentError('importsRoot must be within userRoot');
    }
  }

  final String userRoot;
  final String importsRoot;
  final String batchId;
  final Map<String, ImportItemRecord> _items = {};
  final List<ImportArtifactRecord> _artifacts = [];
  final Set<ImportArtifactRecord> _artifactIdentities = Set.identity();
  final Set<int> _entryIds = {};

  List<ImportArtifactSnapshot> get artifacts =>
      List.unmodifiable(_artifacts.map((record) => record.snapshot));
  List<ImportItemRecord> get items => List.unmodifiable(_items.values);

  ImportItemRecord registerItem(String itemId) {
    _requiredId(itemId, 'itemId');
    if (_items.containsKey(itemId)) throw StateError('Item already registered');
    return _items[itemId] = ImportItemRecord._(itemId);
  }

  ImportItemRecord _item(String itemId) =>
      _items[itemId] ?? (throw StateError('Unknown import item'));

  ImportItemRecord item(String itemId) => _item(itemId);

  void _checkRecord(ImportArtifactRecord record) {
    if (!_artifactIdentities.contains(record)) {
      throw StateError('Unknown artifact');
    }
  }

  void _checkReservation(ImportTargetReservation reservation, String path) {
    if (reservation.isReleased ||
        reservation.importsRoot != importsRoot ||
        reservation.path != path) {
      throw StateError('Target reservation does not match artifact');
    }
  }

  /// Record only after the exclusive create call has actually succeeded.
  /// The caller retains the real file handle as the ownership evidence.
  ImportArtifactRecord recordExclusiveCreate({
    required String itemId,
    required String path,
    required ImportTargetReservation reservation,
  }) {
    _item(itemId);
    final target = _insideRoot(importsRoot, path);
    _checkReservation(reservation, target);
    if (!reservation.isWriting || reservation.isUncertain) {
      throw StateError('Creation requires an active writer reservation');
    }
    final record = ImportArtifactRecord._(
      itemId: itemId,
      path: target,
      ownership: ImportArtifactOwnership.owned,
      origin: ImportArtifactOrigin.exclusiveCreate,
      writeState: ImportArtifactWriteState.writing,
      reservation: reservation,
    );
    _artifacts.add(record);
    _artifactIdentities.add(record);
    return record;
  }

  ImportArtifactRecord recordCandidate({
    required String itemId,
    required String path,
    required String reason,
    ImportArtifactWriteState writeState = ImportArtifactWriteState.unknown,
    ImportTargetReservation? reservation,
  }) {
    _item(itemId);
    _requiredId(reason, 'reason');
    final target = _insideRoot(importsRoot, path);
    if (reservation != null) {
      _checkReservation(reservation, target);
      if (writeState == ImportArtifactWriteState.writing &&
          !reservation.isWriting) {
        throw StateError('Writing requires an active reservation');
      }
    }
    final record = ImportArtifactRecord._(
      itemId: itemId,
      path: target,
      ownership: ImportArtifactOwnership.candidate,
      origin: ImportArtifactOrigin.unconfirmed,
      writeState: writeState,
      reservation: reservation,
      uncertaintyReason: reason,
    );
    _artifacts.add(record);
    _artifactIdentities.add(record);
    return record;
  }

  /// Only the caller with a proven no-replace move may set [verifiedMove].
  /// The old path is retained for diagnostics; it is not a deletion target.
  void recordMove(
    ImportArtifactRecord record, {
    required String destination,
    required ImportTargetReservation reservation,
    required bool verifiedMove,
  }) {
    _checkRecord(record);
    final target = _insideRoot(importsRoot, destination);
    _checkReservation(reservation, target);
    if (record._handedOff ||
        record._activeUses != 0 ||
        record._writeState != ImportArtifactWriteState.finished ||
        record._referenceState != ImportArtifactReferenceState.unreferenced ||
        reservation.isWriting ||
        reservation.isCleaning ||
        reservation.isUncertain ||
        reservation.isCleanupPending ||
        reservation.activeUses != 0 ||
        target == record.path) {
      throw StateError('Artifact is not available for move');
    }
    record._previousPaths.add(record._path);
    record._path = target;
    record._reservation = reservation;
    if (record._ownership == ImportArtifactOwnership.owned && verifiedMove) {
      record._origin = ImportArtifactOrigin.verifiedMove;
    } else {
      record._ownership = ImportArtifactOwnership.candidate;
      record._origin = ImportArtifactOrigin.unconfirmed;
      record._uncertaintyReason = 'Move ownership is unconfirmed';
    }
  }

  void recordWriteFinished(
    ImportArtifactRecord record, {
    required bool confirmed,
  }) {
    _checkRecord(record);
    if (record._writeState != ImportArtifactWriteState.writing) {
      throw StateError('Artifact is not being written');
    }
    record._reservation?.finishWrite(confirmed: confirmed);
    record._writeState =
        confirmed
            ? ImportArtifactWriteState.finished
            : ImportArtifactWriteState.unknown;
    if (!confirmed) markUncertain(record, 'Writer exit is unconfirmed');
  }

  void markUncertain(ImportArtifactRecord record, String reason) {
    _checkRecord(record);
    _requiredId(reason, 'reason');
    record._ownership = ImportArtifactOwnership.candidate;
    record._origin = ImportArtifactOrigin.unconfirmed;
    record._uncertaintyReason = reason;
  }

  /// A later exit confirmation makes the write state known, but does not
  /// restore ownership lost when the outcome was uncertain.
  void confirmUncertainWriterExited(ImportArtifactRecord record) {
    _checkRecord(record);
    if (record._writeState != ImportArtifactWriteState.unknown) {
      throw StateError('Writer state is not unknown');
    }
    final reservation = record._reservation;
    if (reservation != null && reservation.isUncertain) {
      reservation.confirmOperationExited();
    }
    record._writeState = ImportArtifactWriteState.finished;
  }

  void recordReference(
    ImportArtifactRecord record,
    ImportArtifactReferenceState state,
  ) {
    _checkRecord(record);
    record._referenceState = state;
  }

  void recordUseStarted(ImportArtifactRecord record) {
    _checkRecord(record);
    if (record._handedOff) throw StateError('Artifact was handed off');
    record._reservation?._beginUse();
    record._activeUses++;
  }

  void recordUseFinished(ImportArtifactRecord record) {
    _checkRecord(record);
    if (record._activeUses == 0) throw StateError('No active artifact use');
    record._reservation?._finishUse();
    record._activeUses--;
  }

  void recordHandoff(ImportArtifactRecord record) {
    _checkRecord(record);
    if (record._writeState != ImportArtifactWriteState.finished ||
        record._activeUses != 0 ||
        record._handedOff) {
      throw StateError('Artifact is not ready for handoff');
    }
    record._handedOff = true;
  }

  void beginDatabaseWrite(String itemId) {
    final item = _item(itemId);
    if (item._databaseState != ImportItemDatabaseState.notPersisted) {
      throw StateError('Database write already started');
    }
    item._databaseState = ImportItemDatabaseState.writeStarted;
  }

  void recordEntryBinding(
    String itemId, {
    required int entryId,
    required String mediaPath,
  }) {
    final item = _item(itemId);
    if ((item._databaseState != ImportItemDatabaseState.writeStarted &&
            item._databaseState != ImportItemDatabaseState.outcomeUnknown) ||
        item._entryId != null ||
        entryId <= 0 ||
        _entryIds.contains(entryId)) {
      throw StateError('Cannot bind this entry');
    }
    final binding = _insideRoot(importsRoot, mediaPath);
    item._entryId = entryId;
    item._mediaBinding = binding;
    _entryIds.add(entryId);
    // A successful insert return resolves the provisional uncertainty caused
    // by cancellation while that insert was still in flight.
    if (item._databaseState == ImportItemDatabaseState.outcomeUnknown) {
      item._databaseState = ImportItemDatabaseState.writeStarted;
    }
  }

  /// Only call on explicit confirmation that the queued action never ran.
  void confirmNeverExecuted(String itemId) {
    final item = _item(itemId);
    if (item._databaseState != ImportItemDatabaseState.writeStarted ||
        item._entryId != null) {
      throw StateError('Cannot confirm that the action never executed');
    }
    item._databaseState = ImportItemDatabaseState.notPersisted;
  }

  void confirmPersisted(String itemId) {
    final item = _item(itemId);
    if (item._databaseState != ImportItemDatabaseState.writeStarted ||
        item._entryId == null) {
      throw StateError('Entry binding is not confirmed');
    }
    item._databaseState = ImportItemDatabaseState.persisted;
  }

  void markDatabaseOutcomeUnknown(String itemId) {
    final item = _item(itemId);
    if (item._databaseState != ImportItemDatabaseState.writeStarted &&
        item._databaseState != ImportItemDatabaseState.rollbackPending) {
      throw StateError('No in-flight database operation');
    }
    item._databaseState = ImportItemDatabaseState.outcomeUnknown;
  }

  void beginRollback(String itemId) {
    final item = _item(itemId);
    if (item._entryId == null ||
        (item._databaseState != ImportItemDatabaseState.writeStarted &&
            item._databaseState != ImportItemDatabaseState.persisted &&
            item._databaseState != ImportItemDatabaseState.outcomeUnknown)) {
      throw StateError('No confirmed entry binding for rollback');
    }
    item._databaseState = ImportItemDatabaseState.rollbackPending;
  }

  /// Only call after the database transaction has confirmed its commit.
  void confirmRollback(String itemId) {
    final item = _item(itemId);
    if (item._databaseState != ImportItemDatabaseState.rollbackPending) {
      throw StateError('Rollback has not started');
    }
    item._databaseState = ImportItemDatabaseState.rollbackConfirmed;
  }
}
