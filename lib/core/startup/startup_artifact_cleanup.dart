import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../logging/app_logger.dart';

final startupArtifactCleanupProvider = FutureProvider<void>((ref) async {
  await StartupArtifactCleanupService().cleanup();
});

class StartupArtifactCleanupService {
  Future<int> cleanup({List<Directory>? scanDirectories}) async {
    final deletedPaths = <String>{};
    final directories = await _resolveScanDirectories(scanDirectories);

    for (final directory in directories) {
      if (!await directory.exists()) {
        continue;
      }

      await for (final entity in directory.list(recursive: false)) {
        final path = entity.path;
        if (!_isStartupCleanupTarget(path)) {
          continue;
        }

        try {
          await entity.delete(recursive: true);
          deletedPaths.add(path);
        } catch (e, stackTrace) {
          AppLogger().warning(
            '[StartupCleanup] failed to delete startup artifact: $path',
          );
          AppLogger().error(
            '[StartupCleanup] delete error',
            error: e,
            stackTrace: stackTrace,
          );
        }
      }
    }

    if (deletedPaths.isNotEmpty) {
      AppLogger().info(
        '[StartupCleanup] removed ${deletedPaths.length} temporary artifacts',
      );
    }

    return deletedPaths.length;
  }

  Future<List<Directory>> _resolveScanDirectories(
    List<Directory>? scanDirectories,
  ) async {
    if (scanDirectories != null) {
      return _deduplicateDirectories(scanDirectories);
    }

    final appTempDir = await getTemporaryDirectory();
    return _deduplicateDirectories([appTempDir, Directory.systemTemp]);
  }

  List<Directory> _deduplicateDirectories(List<Directory> directories) {
    final seen = <String>{};
    final deduplicated = <Directory>[];
    for (final directory in directories) {
      final normalized = p.normalize(directory.path);
      if (seen.add(normalized)) {
        deduplicated.add(directory);
      }
    }
    return deduplicated;
  }

  bool _isStartupCleanupTarget(String path) {
    final basename = p.basename(path).toLowerCase();

    final isExportZip =
        basename.startsWith('omao_') && basename.endsWith('.zip');
    final isImportExtractDir = basename.startsWith('omao_zip_');

    return isExportZip || isImportExtractDir;
  }
}
