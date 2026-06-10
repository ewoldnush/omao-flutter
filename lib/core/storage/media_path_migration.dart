import 'dart:io';

import 'package:drift/drift.dart';

import '../database/app_database.dart';
import '../database/daos/resonance_dao.dart';
import 'media_path_resolver.dart';

/// 启动时将旧版绝对路径迁移为相对路径，修复 iOS 沙盒 UUID 变更后的断链。
class MediaPathMigration {
  static Future<int> repairStoredPaths(
    ResonanceDao dao,
    MediaPathResolver resolver,
  ) async {
    var repaired = 0;

    final entries = await dao.getAllEntries();
    for (final entry in entries) {
      final nextFilePath = await _normalizeIfNeeded(
        resolver,
        entry.filePath,
      );
      final nextCoverPath = await _normalizeIfNeeded(
        resolver,
        entry.coverPath,
      );
      final nextSignalPath = await _normalizeIfNeeded(
        resolver,
        entry.signalFilePath,
      );

      if (nextFilePath == null &&
          nextCoverPath == null &&
          nextSignalPath == null) {
        continue;
      }

      await dao.updateEntry(
        AudioEntriesCompanion(
          id: Value(entry.id),
          title: Value(entry.title),
          filePath: Value(nextFilePath ?? entry.filePath),
          coverPath: Value(nextCoverPath ?? entry.coverPath),
          durationMs: Value(entry.durationMs),
          signalFilePath: Value(nextSignalPath ?? entry.signalFilePath),
          mediaType: Value(entry.mediaType),
          artist: Value(entry.artist),
          album: Value(entry.album),
          createdAt: Value(entry.createdAt),
          updatedAt: Value(entry.updatedAt),
        ),
      );
      repaired++;
    }

    final collections = await dao.getAllCollections();
    for (final collection in collections) {
      final nextCoverPath = await _normalizeIfNeeded(
        resolver,
        collection.coverPath,
      );
      if (nextCoverPath == null) {
        continue;
      }

      await dao.updateCollection(
        AudioCollectionsCompanion(
          id: Value(collection.id),
          title: Value(collection.title),
          coverPath: Value(nextCoverPath),
          description: Value(collection.description),
          createdAt: Value(collection.createdAt),
        ),
      );
      repaired++;
    }

    final subtitles = await dao.getAllSubtitles();
    for (final subtitle in subtitles) {
      final nextPath = await _normalizeIfNeeded(resolver, subtitle.filePath);
      if (nextPath == null) {
        continue;
      }

      await dao.updateSubtitlePath(subtitle.id, nextPath);
      repaired++;
    }

    final signalFiles = await dao.getAllSignalFiles();
    for (final signalFile in signalFiles) {
      final nextPath = await _normalizeIfNeeded(resolver, signalFile.filePath);
      if (nextPath == null) {
        continue;
      }

      await dao.updateSignalFilePath(signalFile.id, nextPath);
      repaired++;
    }

    final scriptFiles = await dao.getAllScriptFiles();
    for (final scriptFile in scriptFiles) {
      final nextPath = await _normalizeIfNeeded(resolver, scriptFile.filePath);
      if (nextPath == null) {
        continue;
      }

      await dao.updateScriptFilePath(scriptFile.id, nextPath);
      repaired++;
    }

    // if (repaired > 0) {
    //   AppLogger().info(
    //     '[MediaPath] repaired stored paths for $repaired records',
    //   );
    // }

    return repaired;
  }

  static Future<String?> _normalizeIfNeeded(
    MediaPathResolver resolver,
    String? storedPath,
  ) async {
    if (storedPath == null || storedPath.trim().isEmpty) {
      return null;
    }

    final resolved = resolver.resolve(storedPath);
    if (!await File(resolved).exists()) {
      return null;
    }

    final normalized = resolver.toStoredPath(resolved);
    return normalized == storedPath ? null : normalized;
  }
}
