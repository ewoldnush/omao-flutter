import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/audio_artwork_bridge.dart';
import 'package:omao_app/features/resonance/application/services/import_artifact_lifecycle.dart';
import 'package:omao_app/features/resonance/application/services/owned_artwork_extraction.dart';
import 'package:omao_app/features/resonance/domain/models/import_transaction_contract.dart';

class _Bridge extends AudioArtworkBridge {
  _Bridge(this.bytes);
  final Uint8List bytes;
  @override
  Future<Uint8List?> readEmbeddedArtwork({required String inputPath}) async =>
      bytes;
}

class _Owned implements ImportOwnedDirectory, ImportOwnedDirectoryBackend {
  String? outputName;
  bool cleaned = false;
  final content = <int>[];
  @override
  String get path => '/owned';
  @override
  Future<ImportOwnedDirectory> allocate({
    required ImportStorageScope scope,
    required String itemId,
    required ImportArtifactKind kind,
  }) async => this;
  @override
  Future<void> copyFrom(Stream<List<int>> input, String outputName) async {
    this.outputName = outputName;
    await for (final chunk in input) {
      content.addAll(chunk);
    }
  }

  @override
  Future<void> cancelAndWait() async {}
  @override
  Future<void> cleanup() async => cleaned = true;
}

class _DelayedBridge extends AudioArtworkBridge {
  final result = Completer<Uint8List?>();
  @override
  Future<Uint8List?> readEmbeddedArtwork({required String inputPath}) =>
      result.future;
}

void main() {
  test('resonance.import.artwork.owned-copy-preserves-format', () async {
    final bytes = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2, 3, 4]);
    final backend = _Owned();
    final manager = ImportArtifactLifecycle(
      scope: const ImportStorageScope(userRoot: '/user', storageEpoch: 1),
      backend: backend,
    );
    final artifact = await manager.allocate('item', ImportArtifactKind.cover);
    final path = await OwnedArtworkExtraction(
      _Bridge(bytes),
    ).extract(inputPath: '/input', artifact: artifact);
    expect(path, '/owned/cover.png');
    expect(backend.outputName, 'cover.png');
    expect(backend.content, bytes);
  });

  test('resonance.import.artwork.cancel-waits-native-reader', () async {
    final backend = _Owned();
    final bridge = _DelayedBridge();
    final manager = ImportArtifactLifecycle(
      scope: const ImportStorageScope(userRoot: '/user', storageEpoch: 1),
      backend: backend,
    );
    final artifact = await manager.allocate('item', ImportArtifactKind.cover);
    final extraction = OwnedArtworkExtraction(
      bridge,
    ).extract(inputPath: '/input', artifact: artifact);
    final error = expectLater(
      extraction,
      throwsA(isA<ImportArtifactTaskCancelled>()),
    );
    final cleanup = artifact.discard();
    await Future<void>.delayed(Duration.zero);
    expect(backend.cleaned, isFalse);
    bridge.result.complete(Uint8List.fromList([1, 2, 3]));
    await cleanup;
    await error;
    expect(backend.cleaned, isTrue);
    expect(backend.outputName, isNull);
  });
}
