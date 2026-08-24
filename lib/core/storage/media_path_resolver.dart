import 'dart:io';

import 'package:path/path.dart' as p;

/// 将 DB 中的媒体路径解析为当前沙盒下的可用绝对路径，并在入库时归一化为相对路径。
class MediaPathResolver {
  MediaPathResolver({
    required this.importDirectory,
    required this.userRoot,
    String? avatarDirectory,
  }) : avatarDirectory = avatarDirectory ?? p.join(userRoot, 'avatars');

  final String importDirectory;
  final String userRoot;
  final String avatarDirectory;

  /// 入库时保存：imports 下存相对 `importDirectory` 的路径（可含子目录）。
  String toStoredPath(String absolutePath) {
    final trimmed = absolutePath.trim();
    if (trimmed.isEmpty) {
      return trimmed;
    }

    final normalized = p.normalize(trimmed);
    if (_isUnder(normalized, importDirectory)) {
      return p.relative(normalized, from: importDirectory);
    }
    if (_isUnder(normalized, avatarDirectory)) {
      return p.relative(normalized, from: userRoot);
    }
    if (_isUnder(normalized, userRoot)) {
      return p.relative(normalized, from: userRoot);
    }
    return p.basename(normalized);
  }

  /// 读取/播放时解析：兼容旧版绝对路径与新版相对路径。
  String resolve(String storedPath) {
    final trimmed = storedPath.trim();
    if (trimmed.isEmpty) {
      return trimmed;
    }

    final normalized = p.normalize(trimmed);
    if (p.isAbsolute(normalized)) {
      if (_isUnder(normalized, importDirectory) ||
          _isUnder(normalized, avatarDirectory) ||
          _isUnder(normalized, userRoot)) {
        return normalized;
      }
      return p.join(importDirectory, p.basename(normalized));
    }

    if (normalized.startsWith('imports${p.separator}') ||
        normalized.startsWith('avatars${p.separator}')) {
      return p.join(userRoot, normalized);
    }

    return p.join(importDirectory, normalized);
  }

  /// 按优先级列出可能存在的绝对路径（含 legacy basename-only 回退）。
  Iterable<String> resolveCandidates(String storedPath) sync* {
    final trimmed = storedPath.trim();
    if (trimmed.isEmpty) {
      return;
    }

    yield resolve(trimmed);

    final normalized = p.normalize(trimmed);
    if (p.isAbsolute(normalized) ||
        normalized.contains(p.separator) ||
        normalized.startsWith('imports${p.separator}') ||
        normalized.startsWith('avatars${p.separator}')) {
      return;
    }

    // 旧版仅存 basename 时，翻译字幕实际位于 translated_subtitles/。
    yield p.join(importDirectory, 'translated_subtitles', normalized);
  }

  /// 返回磁盘上实际存在的路径；均不存在时为 null。
  Future<String?> resolveExisting(String storedPath) async {
    for (final candidate in resolveCandidates(storedPath)) {
      if (await _fileExists(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  Future<bool> _fileExists(String path) async {
    if (path.isEmpty) {
      return false;
    }
    return File(path).exists();
  }

  bool _isUnder(String path, String parent) {
    final normalizedParent = p.normalize(parent);
    if (path == normalizedParent) {
      return true;
    }
    return p.isWithin(normalizedParent, path);
  }
}
