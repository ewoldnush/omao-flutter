import 'dart:async';

import '../../../../core/storage/anchored_file_system.dart';
import '../../domain/models/import_transaction_contract.dart';
import 'anchored_artifact_backend.dart';
import 'anchored_import_directory.dart';
import 'import_artifact_lifecycle.dart';
import 'import_space_ledger.dart';
import 'import_ticket_chunk_budget.dart';

/// Isolated stage entry point; existing import flows do not use it yet.
class ImportArtifactStage {
  factory ImportArtifactStage({
    required ImportStorageScope scope,
    required AnchoredFileSystem fileSystem,
    required ImportSpaceTicket ticket,
    required String volumeKey,
    required bool Function(ImportStorageScope) scopeValid,
  }) {
    final backend = AnchoredArtifactBackend(
      scope: scope,
      fileSystem: fileSystem,
      scopeValid: scopeValid,
      budgetFor:
          (directory) => ImportTicketChunkBudget(
            ticket: ticket,
            volumeKey: volumeKey,
            writerId: directory,
            directory: directory,
          ),
    );
    return ImportArtifactStage._(
      backend,
      ImportArtifactLifecycle(scope: scope, backend: backend),
      ticket,
    );
  }

  ImportArtifactStage._(this._backend, this._lifecycle, this._ticket);

  final AnchoredArtifactBackend _backend;
  final ImportArtifactLifecycle _lifecycle;
  final ImportSpaceTicket _ticket;
  final Set<Future<void>> _allocations = {};
  final List<OwnedImportArtifact> _artifacts = [];
  final Map<String, List<OwnedImportArtifact>> _artifactsByItem = {};
  final Set<String> _attemptedItems = {};
  final Map<String, bool> _finishedItems = {};
  bool _closing = false;
  Future<void>? _cancellation;

  Future<OwnedImportArtifact> allocate(
    String itemId,
    ImportArtifactKind kind,
  ) async {
    if (_closing) throw const ImportArtifactWriteCancelled();
    final finished = Completer<void>();
    final barrier = finished.future;
    _allocations.add(barrier);
    _attemptedItems.add(itemId);
    try {
      final artifact = await _lifecycle.allocate(itemId, kind);
      _artifacts.add(artifact);
      (_artifactsByItem[itemId] ??= []).add(artifact);
      if (_closing) {
        await artifact.discard();
        throw const ImportArtifactWriteCancelled();
      }
      return artifact;
    } finally {
      _allocations.remove(barrier);
      finished.complete();
    }
  }

  /// Stops new allocations, waits for in-flight allocations and writers, and
  /// attempts every uncommitted cleanup even if another cleanup fails.
  Future<void> cancelAndWait() {
    _closing = true;
    return _cancellation ??= _cancel().whenComplete(() => _cancellation = null);
  }

  Future<void> _cancel() async {
    final failures = <Object>[];
    Future<void> discard(OwnedImportArtifact artifact) async {
      if (artifact.state == ImportArtifactState.cleaned ||
          artifact.state == ImportArtifactState.referenced) {
        return;
      }
      try {
        await artifact.discard();
      } catch (error) {
        failures.add(error);
      }
    }

    // Signal existing writers before waiting for pending allocations.
    final initial = _artifacts.toSet();
    final cleanups = initial.map(discard).toList();
    while (_allocations.isNotEmpty) {
      await Future.wait(List.of(_allocations));
    }
    await Future.wait(cleanups);
    // Allocations that completed during cancellation clean themselves up.
    await Future.wait(
      _artifacts.where((artifact) => !initial.contains(artifact)).map(discard),
    );
    for (final itemId in _attemptedItems) {
      if (!_backend.hasItem(itemId)) continue;
      final artifacts =
          _artifactsByItem[itemId] ?? const <OwnedImportArtifact>[];
      if (artifacts.any(
        (artifact) => artifact.state != ImportArtifactState.cleaned,
      )) {
        continue;
      }
      try {
        _backend.retryUnclaimedCleanup(itemId);
        _backend.finishItem(itemId, retained: false);
        _finishedItems[itemId] = false;
      } catch (error) {
        failures.add(error);
      }
    }
    failures.addAll(_backend.unconfirmedCreations);
    if (failures.isNotEmpty) throw ImportArtifactCleanupFailures(failures);
  }

  /// Call after no more operations will be added to this item.
  void finishItem(String itemId, {required bool retained}) {
    final finished = _finishedItems[itemId];
    if (finished != null) {
      if (finished != retained) {
        throw StateError('Item was finished with a different result');
      }
      return;
    }
    if (_allocations.isNotEmpty) {
      throw StateError('Allocations are still active');
    }
    final artifacts = _artifactsByItem[itemId] ?? const <OwnedImportArtifact>[];
    if (artifacts.any(
      (artifact) =>
          artifact.state != ImportArtifactState.cleaned &&
          artifact.state != ImportArtifactState.referenced,
    )) {
      throw StateError('Item artifacts are still active');
    }
    _backend.finishItem(itemId, retained: retained);
    _finishedItems[itemId] = retained;
  }

  List<AnchoredCreationFailure> get unconfirmedCreations =>
      _backend.unconfirmedCreations;

  void retryUnclaimedCleanup(String itemId) =>
      _backend.retryUnclaimedCleanup(itemId);

  /// No ticket is released while an allocation or uncommitted artifact is live.
  Future<void> releaseAfterWritersExit() async {
    _closing = true;
    if (_cancellation != null ||
        _allocations.isNotEmpty ||
        _artifacts.any(
          (artifact) =>
              artifact.state != ImportArtifactState.cleaned &&
              artifact.state != ImportArtifactState.referenced,
        )) {
      throw StateError('Artifact operations have not finished');
    }
    await _ticket.releaseAfterWritersExit();
  }
}

class ImportArtifactCleanupFailures implements Exception {
  ImportArtifactCleanupFailures(List<Object> failures)
    : failures = List.unmodifiable(failures);
  final List<Object> failures;
}
