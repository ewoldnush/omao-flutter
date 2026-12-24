import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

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

    // Capture every raw field before changing any of them. In particular, do
    // not let an earlier migration influence the interpretation of later rows.
    final entries = await dao.getAllEntries();
    final collections = await dao.getAllCollections();
    final subtitles = await dao.getAllSubtitles();
    final signalFiles = await dao.getAllSignalFiles();
    final scriptFiles = await dao.getAllScriptFiles();
    for (final entry in entries) {
      final nextFilePath = await _normalizeIfNeeded(resolver, entry.filePath);
      final nextCoverPath = await _normalizeIfNeeded(resolver, entry.coverPath);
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

    for (final subtitle in subtitles) {
      final nextPath = await _normalizeIfNeeded(resolver, subtitle.filePath);
      if (nextPath == null) {
        continue;
      }

      await dao.updateSubtitlePath(subtitle.id, nextPath);
      repaired++;
    }

    for (final signalFile in signalFiles) {
      final nextPath = await _normalizeIfNeeded(resolver, signalFile.filePath);
      if (nextPath == null) {
        continue;
      }

      await dao.updateSignalFilePath(signalFile.id, nextPath);
      repaired++;
    }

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
    if (storedPath == null ||
        storedPath.isEmpty ||
        storedPath.contains('\u0000')) {
      return null;
    }
    // Never interpret an untrusted old absolute path or a basename as a
    // uniquely identified file merely because a same-named file exists.
    if (!p.isAbsolute(storedPath) || p.split(storedPath).contains('..')) {
      return null;
    }
    final normalized = p.normalize(storedPath);
    final imports = p.normalize(resolver.importDirectory);
    final userRoot = p.normalize(resolver.userRoot);
    if (!p.isWithin(userRoot, normalized)) return null;
    final relativeToRoot = p.relative(normalized, from: userRoot);
    var current = userRoot;
    try {
      for (final component in p.split(relativeToRoot)) {
        current = p.join(current, component);
        final kind = await FileSystemEntity.type(current, followLinks: false);
        if (kind == FileSystemEntityType.notFound ||
            kind == FileSystemEntityType.link) {
          return null;
        }
      }
      if (await FileSystemEntity.type(normalized, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
    } on FileSystemException {
      return null;
    }
    final relative =
        p.isWithin(imports, normalized)
            ? p.relative(normalized, from: imports)
            : relativeToRoot;
    return relative == storedPath ? null : relative;
  }
}
