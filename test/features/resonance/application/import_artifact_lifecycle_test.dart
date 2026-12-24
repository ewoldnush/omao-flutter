import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/import_artifact_lifecycle.dart';
import 'package:omao_app/features/resonance/domain/models/import_transaction_contract.dart';

class _Owned implements ImportOwnedDirectory {
  final done = Completer<void>();
  bool writing = false;
  bool cleaned = false;

  @override
  String get path => '/owned/operation';
  @override
  Future<void> copyFrom(Stream<List<int>> input, String outputName) async {
    writing = true;
    try {
      await done.future;
    } finally {
      writing = false;
    }
  }

  @override
  Future<void> cancelAndWait() async {
    await done.future;
  }

  @override
  Future<void> cleanup() async {
    if (writing) throw StateError('Writer still active');
    cleaned = true;
  }
}

class _Backend implements ImportOwnedDirectoryBackend {
  final owned = _Owned();
  @override
  Future<ImportOwnedDirectory> allocate({
    required ImportStorageScope scope,
    required String itemId,
    required ImportArtifactKind kind,
  }) async => owned;
}

void main() {
  test('resonance.import.artifact.cancel-waits-for-writer', () async {
    final backend = _Backend();
    final manager = ImportArtifactLifecycle(
      scope: const ImportStorageScope(userRoot: '/user', storageEpoch: 1),
      backend: backend,
    );
    final artifact = await manager.allocate('item', ImportArtifactKind.media);
    final write = artifact.copyFrom(const Stream.empty(), 'audio.mp3');
    final cleanup = artifact.discard();
    expect(artifact.state, ImportArtifactState.cleaning);
    expect(backend.owned.cleaned, isFalse);
    backend.owned.done.complete();
    await write;
    await cleanup;
    expect(backend.owned.cleaned, isTrue);
    expect(artifact.state, ImportArtifactState.cleaned);
  });

  test('resonance.import.artifact.referenced-refuses-cleanup', () async {
    final backend = _Backend();
    final manager = ImportArtifactLifecycle(
      scope: const ImportStorageScope(userRoot: '/user', storageEpoch: 1),
      backend: backend,
    );
    final artifact = await manager.allocate('item', ImportArtifactKind.media);
    backend.owned.done.complete();
    await artifact.copyFrom(const Stream.empty(), 'audio.mp3');
    artifact.markReferenced();
    expect(artifact.discard, throwsStateError);
    expect(backend.owned.cleaned, isFalse);
  });
}
