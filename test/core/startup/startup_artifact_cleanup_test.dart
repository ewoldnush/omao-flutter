import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/startup/startup_artifact_cleanup.dart';
import 'package:path/path.dart' as p;

import '../../support/test_resources.dart';

void main() {
  group('core.startup.cleanup', () {
    late Directory root;
    late TestResources resources;

    setUp(() async {
      resources = TestResources();
      root = await resources.temporaryDirectory('omao_cleanup_test_');
    });

    tearDown(() => resources.dispose());

    test('removes-temp-only', () async {
      final zipTemp =
          await Directory(p.join(root.path, 'omao_zip_session')).create();
      final coverTemp =
          await Directory(
            p.join(root.path, 'omao_cover_staging_session'),
          ).create();
      final exportZip =
          await File(p.join(root.path, 'omao_export.zip')).create();
      final importFile = await File(
        p.join(root.path, 'imports', 'kept.mp3'),
      ).create(recursive: true);
      final unrelatedZip = await File(p.join(root.path, 'backup.zip')).create();
      final pickerFile = await File(
        p.join(root.path, 'file_picker', 'picker-copy.zip'),
      ).create(recursive: true);

      final count = await StartupArtifactCleanupService().cleanup(
        scanDirectories: [root, Directory(p.join(root.path, 'file_picker'))],
      );

      expect(count, 4);
      expect(await zipTemp.exists(), isFalse);
      expect(await coverTemp.exists(), isFalse);
      expect(await exportZip.exists(), isFalse);
      expect(await pickerFile.exists(), isFalse);
      expect(await importFile.exists(), isTrue);
      expect(await unrelatedZip.exists(), isTrue);
    });
  });

  test('core.startup.cleanup.failure-degrades', () async {
    final cleanup = _FailingCleanupService();
    final container = ProviderContainer(
      overrides: [
        startupArtifactCleanupServiceProvider.overrideWithValue(cleanup),
      ],
    );
    addTearDown(container.dispose);

    await container.read(startupArtifactCleanupProvider.future);

    expect(cleanup.calls, 1);
    expect(container.read(startupArtifactCleanupProvider).hasError, isFalse);
  });
}

class _FailingCleanupService extends StartupArtifactCleanupService {
  var calls = 0;

  @override
  Future<int> cleanup({List<Directory>? scanDirectories}) async {
    calls++;
    throw StateError('temporary storage is unavailable');
  }
}
