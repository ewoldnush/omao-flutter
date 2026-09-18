import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/logging/app_logger.dart';
import '../../domain/models/audio_entry.dart';
import '../../domain/models/subtitle.dart';
import '../../domain/repositories/resonance_repository.dart';

class ExportService {
  ExportService(
    this._repository, {
    bool Function()? isAndroid,
    bool Function()? isIOS,
  }) : _isAndroid = isAndroid ?? _defaultIsAndroid,
       _isIOS = isIOS ?? _defaultIsIOS;

  final ResonanceRepository _repository;
  final bool Function() _isAndroid;
  final bool Function() _isIOS;

  static bool _defaultIsAndroid() => Platform.isAndroid;
  static bool _defaultIsIOS() => Platform.isIOS;

  /// 导出条目为 ZIP 压缩包并保存到用户选择的路径。
  /// [onProgress] 回调参数: (已处理文件数, 总文件数)。
  Future<String?> exportEntry(
    AudioEntry entry, {
    void Function(int current, int total)? onProgress,
  }) async {
    final mediaFile = File(entry.filePath);
    if (!await mediaFile.exists()) {
      throw Exception('媒体文件不存在');
    }

    final filesToPack = await _buildEntryArchiveFiles(entry);

    final total = filesToPack.length;
    onProgress?.call(0, total);

    final defaultName = _buildDefaultZipName(entry);
    final tempZipPath = await _newTempZipPath(defaultName);

    // 转换为 { archiveName: diskPath } 以便传给 Isolate
    final pathsToPack = filesToPack.map(
      (archiveName, diskPath) => MapEntry(archiveName, diskPath),
    );

    // 在独立 Isolate 中同步执行 ZIP 编码，避免阻塞主线程
    // 使用真正的 store 模式（compression method 0）确保与 Android 解压器兼容
    await Isolate.run(() {
      final encoder = ZipFileEncoder()..create(tempZipPath);
      try {
        for (final mapEntry in pathsToPack.entries) {
          final stream = InputFileStream(mapEntry.value);
          final archiveFile = ArchiveFile.stream(mapEntry.key, stream);
          archiveFile.compression = CompressionType.none;
          encoder.addArchiveFile(archiveFile);
        }
      } finally {
        encoder.closeSync();
      }
    });

    onProgress?.call(total, total);

    final tempZip = File(tempZipPath);
    if (!await tempZip.exists() || await tempZip.length() == 0) {
      throw Exception('压缩导出文件失败');
    }

    final resolvedPath = await _saveZipFile(
      tempZip,
      dialogTitle: '导出条目',
      fileName: defaultName,
    );
    await _safeDeleteTempFile(tempZipPath);
    if (resolvedPath == null) return null;

    // ignore: avoid_print
    print('[OMAO_EXPORT] Saved to: $resolvedPath');

    return resolvedPath;
  }

  /// 一键导出所有音频条目为单个 ZIP（每个条目一个子目录）。
  /// [onProgress] 回调参数: (已处理数, 总数)。
  /// [cancelToken] 允许外部取消导出过程。
  Future<String?> exportAll({
    void Function(int current, int total)? onProgress,
    ExportCancelToken? cancelToken,
  }) async {
    final entries = await _repository.getAllEntries();
    if (entries.isEmpty) {
      throw Exception('没有可导出的音频');
    }

    // 收集所有需要打包的文件: { archivePath: diskPath }
    final filesToPack = <String, String>{};
    final usedDirectoryNames = <String>{};
    for (var i = 0; i < entries.length; i++) {
      if (cancelToken?.isCancelled ?? false) break;

      final entry = entries[i];
      onProgress?.call(i, entries.length);

      final entryFiles = await _buildEntryArchiveFiles(entry);
      if (entryFiles.isEmpty) {
        continue;
      }

      final dirName = _ensureUniqueArchiveName(
        _resolveEntryExportBaseName(entry),
        usedNames: usedDirectoryNames,
      );
      for (final file in entryFiles.entries) {
        filesToPack[p.join(dirName, file.key)] = file.value;
      }
    }

    // 用户取消 → 返回 null
    if (cancelToken?.isCancelled ?? false) {
      return null;
    }

    final tempZipPath = await _newTempZipPath('omao_export.zip');
    try {
      // 在独立 Isolate 中执行 ZIP 编码（store 模式，兼容 Android 解压器）
      await Isolate.run(() {
        final encoder = ZipFileEncoder()..create(tempZipPath);
        try {
          for (final mapEntry in filesToPack.entries) {
            final stream = InputFileStream(mapEntry.value);
            final archiveFile = ArchiveFile.stream(mapEntry.key, stream);
            archiveFile.compression = CompressionType.none;
            encoder.addArchiveFile(archiveFile);
          }
        } finally {
          encoder.closeSync();
        }
      });

      // ZIP 编码本身无法中途打断；如果用户在后台打包阶段点击取消，
      // 这里要在落盘前再次拦截，避免后续继续保存并返回“导出成功”。
      if (cancelToken?.isCancelled ?? false) {
        await _safeDeleteTempFile(tempZipPath);
        return null;
      }

      onProgress?.call(entries.length, entries.length);

      final tempZip = File(tempZipPath);
      if (!await tempZip.exists() || await tempZip.length() == 0) {
        throw Exception('压缩导出文件失败');
      }

      final resolvedPath = await _saveZipFile(
        tempZip,
        dialogTitle: '导出全部音声',
        fileName: 'omao_export.zip',
      );
      await _safeDeleteTempFile(tempZipPath);
      if (resolvedPath == null) return null;

      AppLogger().info(
        'Exported all ${entries.length} entries to $resolvedPath',
      );

      return resolvedPath;
    } catch (_) {
      await _safeDeleteTempFile(tempZipPath);
      rethrow;
    }
  }

  String _buildDefaultZipName(AudioEntry entry) {
    final baseName = _resolveEntryExportBaseName(entry);
    return '$baseName.zip';
  }

  /// 基于当前条目的展示名生成 ZIP 内文件名，避免导出时回退到旧文件名。
  Future<Map<String, String>> _buildEntryArchiveFiles(AudioEntry entry) async {
    final mediaFile = File(entry.filePath);
    if (!await mediaFile.exists()) {
      return const <String, String>{};
    }

    final subtitles = await _repository.getSubtitlesForEntry(entry.id);
    final scriptPath = await _repository.getScriptFilePathForEntry(entry.id);
    final baseName = _resolveEntryExportBaseName(entry);
    final archiveFiles = <String, String>{};
    final usedNames = <String>{};

    archiveFiles[_ensureUniqueArchiveName(
          _buildMediaArchiveName(entry, baseName),
          usedNames: usedNames,
        )] =
        entry.filePath;

    if (entry.coverPath != null) {
      final coverFile = File(entry.coverPath!);
      if (await coverFile.exists()) {
        archiveFiles[_ensureUniqueArchiveName(
              _buildSiblingArchiveName(
                baseName: baseName,
                filePath: entry.coverPath!,
              ),
              usedNames: usedNames,
            )] =
            entry.coverPath!;
      }
    }

    for (final subtitle in subtitles) {
      final subtitleFile = File(subtitle.filePath);
      if (!await subtitleFile.exists()) {
        continue;
      }
      archiveFiles[_ensureUniqueArchiveName(
            _buildSubtitleArchiveName(baseName: baseName, subtitle: subtitle),
            usedNames: usedNames,
          )] =
          subtitle.filePath;
    }

    if (scriptPath != null) {
      final scriptFile = File(scriptPath);
      if (await scriptFile.exists()) {
        archiveFiles[_ensureUniqueArchiveName(
              _buildSiblingArchiveName(
                baseName: baseName,
                filePath: scriptPath,
              ),
              usedNames: usedNames,
            )] =
            scriptPath;
      }
    }

    return archiveFiles;
  }

  /// 导出统一以当前标题为基名；若用户把音频扩展名一起输进标题，这里去掉重复扩展。
  String _resolveEntryExportBaseName(AudioEntry entry) {
    final mediaExtension = p.extension(entry.filePath);
    var normalizedTitle = _sanitizeArchiveSegment(entry.title);
    if (mediaExtension.isNotEmpty &&
        normalizedTitle.toLowerCase().endsWith(mediaExtension.toLowerCase())) {
      normalizedTitle = normalizedTitle.substring(
        0,
        normalizedTitle.length - mediaExtension.length,
      );
    }
    if (normalizedTitle.isNotEmpty) {
      return normalizedTitle;
    }
    return _sanitizeArchiveSegment(p.basenameWithoutExtension(entry.filePath));
  }

  String _buildMediaArchiveName(AudioEntry entry, String baseName) {
    return '$baseName${_resolveFileExtension(entry.filePath)}';
  }

  /// 封面、台本等伴生资源跟随音频基名改名，只保留自身扩展名。
  String _buildSiblingArchiveName({
    required String baseName,
    required String filePath,
  }) {
    return '$baseName${_resolveFileExtension(filePath)}';
  }

  /// 默认字幕直接使用基名；翻译字幕追加语言后缀，避免同扩展名时互相覆盖。
  String _buildSubtitleArchiveName({
    required String baseName,
    required SubtitleRef subtitle,
  }) {
    final languageSuffix = _resolveSubtitleLanguageSuffix(subtitle.language);
    final extension = _resolveFileExtension(
      subtitle.filePath,
      fallbackExtension: '.${subtitle.format.name}',
    );
    return languageSuffix == null
        ? '$baseName$extension'
        : '$baseName.$languageSuffix$extension';
  }

  String? _resolveSubtitleLanguageSuffix(String language) {
    final normalized = _sanitizeArchiveSegment(language).toLowerCase();
    if (normalized.isEmpty || normalized == 'default') {
      return null;
    }
    return normalized;
  }

  String _resolveFileExtension(String filePath, {String? fallbackExtension}) {
    final extension = p.extension(filePath);
    if (extension.isNotEmpty) {
      return extension;
    }
    if (fallbackExtension == null || fallbackExtension.isEmpty) {
      return '';
    }
    return fallbackExtension.startsWith('.')
        ? fallbackExtension
        : '.$fallbackExtension';
  }

  /// ZIP 内部文件名和导出包名都要避开路径分隔符与常见非法字符，
  /// 否则会被错误识别成目录或导致保存失败。
  String _sanitizeArchiveSegment(String value) {
    return value
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  String _ensureUniqueArchiveName(
    String candidate, {
    required Set<String> usedNames,
  }) {
    if (usedNames.add(candidate)) {
      return candidate;
    }

    final extension = p.extension(candidate);
    final baseName =
        extension.isEmpty
            ? candidate
            : candidate.substring(0, candidate.length - extension.length);
    var suffix = 2;
    var nextCandidate = '$baseName$suffix$extension';
    while (!usedNames.add(nextCandidate)) {
      suffix++;
      nextCandidate = '$baseName$suffix$extension';
    }
    return nextCandidate;
  }

  static const _mediaStoreChannel = MethodChannel('com.omao/media_store');

  Future<String?> _saveZipFile(
    File sourceZip, {
    required String dialogTitle,
    required String fileName,
  }) async {
    final normalizedName =
        fileName.toLowerCase().endsWith('.zip') ? fileName : '$fileName.zip';

    if (_isAndroid()) {
      return _saveToDownloadsAndroid(sourceZip, normalizedName);
    }

    if (_isIOS()) {
      final bytes = await sourceZip.readAsBytes();
      return FilePicker.platform.saveFile(
        dialogTitle: dialogTitle,
        fileName: normalizedName,
        type: FileType.any,
        bytes: bytes,
      );
    }

    // iOS（以及未走 MediaStore 的 Android）要求 saveFile 必须传 bytes，
    // 由原生层弹出保存对话框并写入用户选择的位置。
    if (_isIOS()) {
      final bytes = await sourceZip.readAsBytes();
      final selectedPath = await FilePicker.platform.saveFile(
        dialogTitle: dialogTitle,
        fileName: normalizedName,
        type: FileType.any,
        bytes: bytes,
      );
      if (selectedPath == null || selectedPath.isEmpty) {
        return null;
      }
      return selectedPath;
    }

    // Desktop：saveFile 仅返回路径，需自行复制文件。
    final selectedPath = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: normalizedName,
      type: FileType.any,
    );
    if (selectedPath == null || selectedPath.isEmpty) {
      return null;
    }
    final normalizedPath =
        selectedPath.toLowerCase().endsWith('.zip')
            ? selectedPath
            : '$selectedPath.zip';
    final targetPath = await _resolveCollision(normalizedPath);
    await sourceZip.copy(targetPath);
    return targetPath;
  }

  Future<String?> _saveToDownloadsAndroid(
    File sourceZip,
    String fileName,
  ) async {
    Future<String?> invokeSave() =>
        _mediaStoreChannel.invokeMethod<String>('saveToDownloads', {
          'sourcePath': sourceZip.path,
          'fileName': fileName,
          'mimeType': 'application/zip',
        });

    try {
      return await invokeSave();
    } on PlatformException catch (error) {
      if (error.code != 'SAVE_FAILED' ||
          error.message != 'STORAGE_PERMISSION_REQUIRED') {
        rethrow;
      }

      final status = await Permission.storage.request();
      if (!status.isGranted) {
        throw Exception('需要存储权限才能导出文件');
      }
      return invokeSave();
    } on MissingPluginException {
      throw Exception('当前设备暂不支持保存到下载目录');
    }
  }

  Future<String> _newTempZipPath(String fileName) async {
    final baseName =
        fileName.toLowerCase().endsWith('.zip')
            ? p.basenameWithoutExtension(fileName)
            : fileName;
    final ts = DateTime.now().millisecondsSinceEpoch;
    final tempDir = await getTemporaryDirectory();
    return p.join(tempDir.path, 'omao_${ts}_$baseName.zip');
  }

  Future<String> _resolveCollision(String originalPath) async {
    if (!await File(originalPath).exists()) {
      return originalPath;
    }

    final directory = p.dirname(originalPath);
    final baseName = p.basenameWithoutExtension(originalPath);
    final extension = p.extension(originalPath);
    var counter = 1;
    var candidate = p.join(directory, '$baseName$counter$extension');
    while (await File(candidate).exists()) {
      counter++;
      candidate = p.join(directory, '$baseName$counter$extension');
    }
    return candidate;
  }

  Future<void> _safeDeleteTempFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // ignore temp cleanup failure
    }
  }
}

/// 轻量取消令牌，用于在导出过程中通知 [ExportService] 停止。
class ExportCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;
}
