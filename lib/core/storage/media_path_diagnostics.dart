import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../logging/app_logger.dart';

/// iOS 等媒体路径失效时的排查日志（绝对路径、沙盒 UUID、中文文件名等）。
class MediaPathDiagnostics {
  static const _tag = '[MediaPathDiag]';

  static final RegExp _iosContainerPattern = RegExp(
    r'/Application/([0-9A-Fa-f-]{36})/',
  );
  static final RegExp _userImportsPattern = RegExp(
    r'/users/([^/]+)/imports/',
  );

  /// 用户存储初始化后记录当前沙盒与 imports 目录概况。
  static Future<void> logUserStorageSnapshot({
    required String userId,
    required String importDirectory,
  }) async {
    final appDir = await getApplicationDocumentsDirectory();
    final importDir = Directory(importDirectory);
    final importExists = await importDir.exists();
    var importFileCount = 0;
    if (importExists) {
      await for (final entity in importDir.list()) {
        if (entity is File) {
          importFileCount++;
        }
      }
    }

    AppLogger().info(
      '$_tag storageSnapshot: '
      'userId=$userId, '
      'appDocuments=${appDir.path}, '
      'containerUuid=${extractIosContainerUuid(appDir.path) ?? 'n/a'}, '
      'importDirectory=$importDirectory, '
      'importDirExists=$importExists, '
      'importFileCount=$importFileCount',
    );
  }

  /// 批量检查条目路径，仅输出缺失文件的汇总（避免刷屏）。
  static Future<void> logMissingEntriesSummary({
    required List<({int id, String title, String filePath})> entries,
    required String importDirectory,
  }) async {
    if (entries.isEmpty) {
      return;
    }

    final missing = <({int id, String title, String filePath})>[];
    for (final entry in entries) {
      final path = entry.filePath.trim();
      if (path.isEmpty) {
        missing.add(entry);
        continue;
      }
      if (!await File(path).exists()) {
        missing.add(entry);
      }
    }

    if (missing.isEmpty) {
      AppLogger().info(
        '$_tag entriesAudit: all ${entries.length} media paths exist on disk',
      );
      return;
    }

    AppLogger().warning(
      '$_tag entriesAudit: ${missing.length}/${entries.length} media paths missing',
    );

    final sample = missing.take(3);
    for (final entry in sample) {
      await logMissingMediaPath(
        storedPath: entry.filePath,
        importDirectory: importDirectory,
        entryId: entry.id,
        entryTitle: entry.title,
        reason: 'entriesAudit',
      );
    }

    if (missing.length > sample.length) {
      AppLogger().warning(
        '$_tag entriesAudit: ... and ${missing.length - sample.length} more missing',
      );
    }
  }

  /// 播放/校验失败时输出单条路径的详细排查信息。
  static Future<void> logMissingMediaPath({
    required String storedPath,
    String? importDirectory,
    int? entryId,
    String? entryTitle,
    String reason = 'playback',
  }) async {
    final normalizedPath = storedPath.trim();
    final appDir = await getApplicationDocumentsDirectory();
    final currentContainerUuid = extractIosContainerUuid(appDir.path);
    final storedContainerUuid = extractIosContainerUuid(normalizedPath);
    final storedUserId = extractUserIdFromPath(normalizedPath);
    final resolvedImportDir =
        importDirectory ??
        (storedUserId == null
            ? null
            : p.join(appDir.path, 'users', storedUserId, 'imports'));
    final fileExists = normalizedPath.isNotEmpty && await File(normalizedPath).exists();
    final pathKind = _classifyPath(normalizedPath);
    final basename = normalizedPath.isEmpty ? '' : p.basename(normalizedPath);

    final buffer = StringBuffer()
      ..write('$_tag missingMedia[$reason]: ')
      ..write('entryId=${entryId ?? 'n/a'}, ')
      ..write('title=${entryTitle ?? 'n/a'}, ')
      ..write('storedPath=$normalizedPath, ')
      ..write('fileExists=$fileExists, ')
      ..write('pathKind=$pathKind, ')
      ..write('storedContainerUuid=${storedContainerUuid ?? 'n/a'}, ')
      ..write('currentContainerUuid=${currentContainerUuid ?? 'n/a'}, ')
      ..write('containerUuidMatch=${storedContainerUuid != null && storedContainerUuid == currentContainerUuid}, ')
      ..write('currentAppDocuments=${appDir.path}');

    if (resolvedImportDir != null) {
      final importDir = Directory(resolvedImportDir);
      final importDirExists = await importDir.exists();
      buffer
        ..write(', expectedImportDir=$resolvedImportDir')
        ..write(', importDirExists=$importDirExists')
        ..write(
          ', storedUnderCurrentImportDir=${p.isWithin(resolvedImportDir, normalizedPath) || p.normalize(normalizedPath).startsWith(p.normalize(resolvedImportDir))}',
        );

      if (basename.isNotEmpty && importDirExists) {
        final lookup = await _lookupBasenameInDirectory(
          importDir,
          basename,
        );
        buffer
          ..write(', basename=$basename')
          ..write(', exactBasenameMatch=${lookup.exactMatch ?? 'none'}')
          ..write(', caseInsensitiveMatch=${lookup.caseInsensitiveMatch ?? 'none'}');
        if (lookup.similarNames.isNotEmpty) {
          buffer.write(', similarInImportDir=${lookup.similarNames.join(' | ')}');
        }
      }
    }

    AppLogger().warning(buffer.toString());
  }

  static String? extractIosContainerUuid(String path) {
    return _iosContainerPattern.firstMatch(path)?.group(1)?.toUpperCase();
  }

  static String? extractUserIdFromPath(String path) {
    return _userImportsPattern.firstMatch(path)?.group(1);
  }

  static String _classifyPath(String path) {
    final normalized = p.normalize(path).toLowerCase();
    if (normalized.contains('${p.separator}imports${p.separator}')) {
      return 'imports';
    }
    if (normalized.contains('file_picker')) {
      return 'file_picker_cache';
    }
    if (normalized.contains('${p.separator}tmp${p.separator}') ||
        normalized.contains('${p.separator}temp${p.separator}')) {
      return 'temporary';
    }
    if (normalized.contains('${p.separator}cache${p.separator}')) {
      return 'cache';
    }
    return 'other';
  }

  static Future<
    ({
      String? exactMatch,
      String? caseInsensitiveMatch,
      List<String> similarNames,
    })
  >
  _lookupBasenameInDirectory(
    Directory directory,
    String basename,
  ) async {
    final targetLower = basename.toLowerCase();

    String? exactMatch;
    String? caseInsensitiveMatch;
    final similarNames = <String>[];

    await for (final entity in directory.list()) {
      if (entity is! File) {
        continue;
      }

      final candidate = p.basename(entity.path);
      if (candidate == basename) {
        exactMatch = entity.path;
        break;
      }

      final candidateLower = candidate.toLowerCase();
      if (candidateLower == targetLower && caseInsensitiveMatch == null) {
        caseInsensitiveMatch = entity.path;
      }

      if (similarNames.length < 5 &&
          (candidateLower.contains(targetLower) ||
              targetLower.contains(candidateLower))) {
        similarNames.add(candidate);
      }
    }

    return (
      exactMatch: exactMatch,
      caseInsensitiveMatch: caseInsensitiveMatch,
      similarNames: similarNames,
    );
  }
}
