import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../features/profile/application/services/app_update_download_service.dart';
import '../logging/app_logger.dart';
import '../storage/import_temp_artifacts.dart';

final startupArtifactCleanupServiceProvider =
    Provider<StartupArtifactCleanupService>(
      (_) => StartupArtifactCleanupService(),
    );

final startupArtifactCleanupProvider = FutureProvider<void>((ref) async {
  try {
    await ref.read(startupArtifactCleanupServiceProvider).cleanup();
  } catch (error, stackTrace) {
    // 启动清理只处理可再生临时文件；失败不能阻断认证与路由启动。
    AppLogger().warning('[StartupCleanup] artifact cleanup failed: $error');
    AppLogger().debug(
      '[StartupCleanup] artifact cleanup stackTrace: $stackTrace',
    );
  }
  if (!Platform.isAndroid) {
    return;
  }
  try {
    final info = await PackageInfo.fromPlatform();
    await AppUpdateDownloadService.instance.cleanupStaleApks(
      installedVersion: info.version,
    );
  } catch (error, stackTrace) {
    AppLogger().warning('[StartupCleanup] apk cleanup failed: $error');
    AppLogger().debug('[StartupCleanup] apk cleanup stackTrace: $stackTrace');
  }
});

/// 冷启动时清理导入/导出残留的临时文件与目录。
class StartupArtifactCleanupService {
  Future<int> cleanup({List<Directory>? scanDirectories}) async {
    final deletedPaths = <String>{};
    final directories = await _resolveScanDirectories(scanDirectories);

    for (final directory in directories) {
      if (!await directory.exists()) {
        continue;
      }

      if (_isFilePickerDirectory(directory.path)) {
        deletedPaths.addAll(await _clearDirectoryContents(directory));
        continue;
      }

      await for (final entity in directory.list(recursive: false)) {
        final path = entity.path;
        if (!_isStartupTempArtifact(path)) {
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

  bool _isStartupTempArtifact(String path) {
    return ImportTempArtifacts.isStartupTempDirectoryTarget(path) ||
        ImportTempArtifacts.isStartupExportZipTarget(path);
  }

  bool _isFilePickerDirectory(String path) {
    return p.basename(path).toLowerCase() ==
        ImportTempArtifacts.filePickerDirName;
  }

  Future<Set<String>> _clearDirectoryContents(Directory directory) async {
    final deletedPaths = <String>{};
    await for (final entity in directory.list(recursive: false)) {
      try {
        await entity.delete(recursive: true);
        deletedPaths.add(entity.path);
      } catch (e, stackTrace) {
        AppLogger().warning(
          '[StartupCleanup] failed to delete file_picker artifact: '
          '${entity.path}',
        );
        AppLogger().error(
          '[StartupCleanup] file_picker delete error',
          error: e,
          stackTrace: stackTrace,
        );
      }
    }
    return deletedPaths;
  }

  Future<List<Directory>> _resolveScanDirectories(
    List<Directory>? scanDirectories,
  ) async {
    if (scanDirectories != null) {
      return _deduplicateDirectories(scanDirectories);
    }

    final appTempDir = await getTemporaryDirectory();
    final cacheDir = await getApplicationCacheDirectory();
    final roots = _deduplicateDirectories([
      appTempDir,
      Directory.systemTemp,
      cacheDir,
    ]);

    final scanTargets = <Directory>[...roots];
    for (final root in roots) {
      final filePickerDir = Directory(
        ImportTempArtifacts.filePickerDirectoryUnder(root),
      );
      if (await filePickerDir.exists()) {
        scanTargets.add(filePickerDir);
      }
    }

    return _deduplicateDirectories(scanTargets);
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
}
