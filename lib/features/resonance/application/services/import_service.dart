import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:charset_converter/charset_converter.dart';
import 'package:enough_convert/enough_convert.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart' as pc;

import '../../../../core/logging/app_logger.dart';
import '../../../../core/storage/import_temp_artifacts.dart';
import '../../../../core/platform/audio_artwork_bridge.dart';
import '../../../../core/platform/audio_embedded_lyrics_extractor.dart';
import '../../../../core/platform/audio_metadata_bridge.dart';
import '../../../../core/platform/media_extraction_bridge.dart';
import '../models/import_preview.dart';
import '../../domain/models/import_result.dart';
import 'media_support.dart';
import 'import_artifact_inventory.dart';
import 'import_preparation_artifacts.dart';
import 'zip_password_verifier.dart';

/// Callback for reporting import progress: (current, total).
typedef ImportProgressCallback = void Function(int current, int total);
typedef MediaDurationResolver = Future<int> Function(String filePath);

/// Cooperative cancellation shared by the import coordinator and service.
///
/// Native media extraction cannot be interrupted by Dart while a platform call
/// is in flight. Every await boundary in the Dart import pipeline checks this
/// token, so cancellation stops the next safe step and triggers cleanup.
class ImportCancellationToken {
  bool _isCancelled = false;

  bool get isCancelled => _isCancelled;

  void cancel() => _isCancelled = true;

  void throwIfCancelled() {
    if (_isCancelled) throw const ImportCancelledException();
  }
}

class ImportCancelledException implements Exception {
  const ImportCancelledException();

  @override
  String toString() => 'ImportCancelledException';
}

/// 导入执行结果（含封面匹配阶段所需的图片路径）。
class ImportExecutionOutcome {
  const ImportExecutionOutcome({
    required this.result,
    this.zipExtractedDir,
    this.coverMatchImagePaths = const [],
    this.preparationArtifacts,
  });

  final ImportResult result;
  final String? zipExtractedDir;
  final List<String> coverMatchImagePaths;
  final ImportPreparationArtifacts? preparationArtifacts;
}

/// File import service: handles previewing and importing files, zip extraction,
/// audio extraction from videos, and automatic resource matching.
class ImportService {
  static const _subtitleExtensions = {'srt', 'vtt', 'lrc', 'sub', 'stl'};
  static const _coverExtensions = {
    'jpg',
    'jpeg',
    'png',
    'tiff',
    'tif',
    'bmp',
    'webp',
    'gif',
    'heif',
    'heic',
    'hdr',
  };
  static const _scriptExtensions = {'md', 'markdown', 'pdf', 'txt'};
  static const _signalExtensions = {'json'};

  static const _subtitlePriority = ['srt', 'vtt', 'sub', 'stl', 'lrc'];
  static const _coverPriority = [
    'jpeg',
    'jpg',
    'png',
    'tiff',
    'tif',
    'gif',
    'webp',
    'bmp',
    'heif',
    'heic',
    'hdr',
  ];
  static const _scriptPriority = ['md', 'markdown', 'pdf', 'txt'];
  static const _cp437ExtendedChars =
      'ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»░▒▓│┤╡╢╖╕╣║╗╝╜╛'
      '┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■ ';

  final String _importDir;
  final MediaExtractionBridge _mediaExtractionBridge;
  final AudioArtworkBridge _audioArtworkBridge;
  final AudioMetadataBridge _audioMetadataBridge;
  final AudioEmbeddedLyricsExtractor _audioEmbeddedLyricsExtractor;
  final MediaDurationResolver _mediaDurationResolver;
  final ZipPasswordVerifier _zipPasswordVerifier;
  final VoidCallback? _onZipWorkerStarted;
  final VoidCallback? _onCoverStagingCreated;
  final ValueChanged<String>? _onZipExtractionDirectoryCreated;
  final String? _nativeImportLibraryPath;
  _ActiveZipWorker? _activeZipWorker;

  String get importDirectory => _importDir;

  ImportService({
    required String importDirectory,
    MediaExtractionBridge? mediaExtractionBridge,
    AudioArtworkBridge? audioArtworkBridge,
    AudioMetadataBridge? audioMetadataBridge,
    AudioEmbeddedLyricsExtractor? audioEmbeddedLyricsExtractor,
    MediaDurationResolver? mediaDurationResolver,
    ZipPasswordVerifier? zipPasswordVerifier,
    @visibleForTesting VoidCallback? onZipWorkerStarted,
    @visibleForTesting VoidCallback? onCoverStagingCreated,
    @visibleForTesting ValueChanged<String>? onZipExtractionDirectoryCreated,
    @visibleForTesting String? nativeImportLibraryPath,
  }) : _importDir = importDirectory,
       _mediaExtractionBridge =
           mediaExtractionBridge ?? MediaExtractionBridge(),
       _audioArtworkBridge = audioArtworkBridge ?? AudioArtworkBridge(),
       _audioMetadataBridge = audioMetadataBridge ?? AudioMetadataBridge(),
       _audioEmbeddedLyricsExtractor =
           audioEmbeddedLyricsExtractor ?? AudioEmbeddedLyricsExtractor(),
       _mediaDurationResolver = mediaDurationResolver ?? _readMediaDuration,
       _zipPasswordVerifier = zipPasswordVerifier ?? ZipPasswordVerifier(),
       _onZipWorkerStarted = onZipWorkerStarted,
       _onCoverStagingCreated = onCoverStagingCreated,
       _onZipExtractionDirectoryCreated = onZipExtractionDirectoryCreated,
       _nativeImportLibraryPath = nativeImportLibraryPath;

  Future<ZipPasswordCheckResult> precheckZipPassword({
    required ImportPreview preview,
    required String password,
  }) =>
      !preview.requiresZipPassword || preview.archivePath == null
          ? Future.value(
            const ZipPasswordCheckResult(ZipPasswordCheckStatus.notRequired),
          )
          : _zipPasswordVerifier.verify(
            zipPath: preview.archivePath!,
            password: password,
          );

  /// Stops the active ZIP worker immediately. The caller must still await the
  /// import future, which owns cleanup of its temporary directory.
  void cancelActiveZipExtraction() => _activeZipWorker?.cancel();

  static Future<int> _readMediaDuration(String filePath) async {
    final player = AudioPlayer();
    try {
      final duration = await player.setFilePath(filePath);
      return duration?.inMilliseconds ?? 0;
    } finally {
      await player.dispose();
    }
  }

  /// Pick regular files (non-zip) using the system file picker.
  Future<List<String>?> pickFiles() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.any,
    );
    return result?.files
        .where((f) => f.path != null)
        .map((f) => f.path!)
        .toList();
  }

  /// Pick a single zip archive.
  Future<String?> pickZipFile() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (result == null || result.files.isEmpty) return null;
    return result.files.first.path;
  }

  Future<ImportPreview> prepareFilesPreview(List<String> paths) async {
    final normalizedPaths = paths
        .map(p.normalize)
        .toSet()
        .toList(growable: false);

    if (normalizedPaths.isEmpty) {
      throw Exception('未选择任何文件');
    }

    if (!_isSingleDirectorySelection(normalizedPaths)) {
      throw Exception('仅支持选择同一级目录中的文件');
    }

    return _buildPreview(normalizedPaths, sourceType: ImportSourceType.files);
  }

  Future<ImportPreview> prepareZipPreview(String zipPath) async {
    // Read only the ZIP central directory (file names) without loading
    // any compressed data into memory. This keeps memory usage minimal
    // even for multi-GB archives.
    List<String> entryNames;
    var requiresZipPassword = false;
    try {
      final inputStream = InputFileStream(zipPath);
      try {
        final directory = ZipDirectory();
        directory.read(inputStream);
        final filteredHeaders =
            directory.fileHeaders
                .where((h) => !h.filename.endsWith('/'))
                .where((h) => !_isHiddenEntry(h.filename))
                .toList();
        requiresZipPassword = filteredHeaders.any(
          (header) => header.generalPurposeBitFlag & 0x1 != 0,
        );
        entryNames = <String>[];
        for (final h in filteredHeaders) {
          entryNames.add(await _repairZipEntryName(h.filename));
        }
      } finally {
        inputStream.close();
      }
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('filter') ||
          msg.contains('bad data') ||
          msg.contains('password') ||
          msg.contains('encrypted')) {
        throw Exception('无法读取压缩包目录，请检查压缩包是否损坏');
      }
      rethrow;
    }

    if (entryNames.isEmpty) {
      throw Exception('压缩包为空或密码错误');
    }

    // Build preview from entry names (no real paths on disk yet)
    return _buildPreview(
      entryNames,
      sourceType: ImportSourceType.zip,
      archivePath: zipPath,
      requiresZipPassword: requiresZipPassword,
    );
  }

  /// 清理导入产生的临时数据（解压目录、FilePicker 缓存 ZIP 等）。
  ///
  /// [extractedDir] 可覆盖 [preview.extractedDir]，用于导入完成后传入
  /// `outcome.zipExtractedDir`。
  Future<void> cleanupImportArtifacts({
    ImportPreview? preview,
    String? extractedDir,
    String? coverStagingDir,
  }) async {
    await deleteDirectoryIfExists(extractedDir ?? preview?.extractedDir);

    final archivePath = preview?.archivePath;
    if (preview?.sourceType == ImportSourceType.zip &&
        archivePath != null &&
        ImportTempArtifacts.isDeletableCachedArchive(archivePath)) {
      await deleteFileIfExists(archivePath);
    }

    await deleteDirectoryIfExists(coverStagingDir);
  }

  Future<void> cleanupPreview(ImportPreview? preview) async {
    await cleanupImportArtifacts(preview: preview);
  }

  /// 将封面图从解压目录迁到独立暂存目录，便于立即删除整包解压 temp。
  Future<({String directory, List<String> paths})> stageCoverMatchImages(
    List<String> sourcePaths,
  ) async {
    if (sourcePaths.isEmpty) {
      return (directory: '', paths: const <String>[]);
    }

    final stagingDir = await Directory.systemTemp.createTemp(
      ImportTempArtifacts.coverStagingPrefix,
    );
    _onCoverStagingCreated?.call();
    final stagedPaths = <String>[];
    final usedNames = <String>{};

    for (final sourcePath in sourcePaths) {
      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) {
        continue;
      }

      final fileName = _uniqueStagingFileName(
        p.basename(sourcePath),
        usedNames,
      );
      final destPath = p.join(stagingDir.path, fileName);

      try {
        await sourceFile.rename(destPath);
      } catch (_) {
        await _copyFileWithRetry(sourcePath, destPath);
        await deleteFileIfExists(sourcePath);
      }
      stagedPaths.add(destPath);
    }

    if (stagedPaths.isEmpty) {
      await deleteDirectoryIfExists(stagingDir.path);
      return (directory: '', paths: const <String>[]);
    }

    return (directory: stagingDir.path, paths: stagedPaths);
  }

  Future<void> deleteDirectoryIfExists(String? directoryPath) async {
    if (directoryPath == null || directoryPath.isEmpty) {
      return;
    }
    try {
      final directory = Directory(directoryPath);
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Import] failed to delete temp directory: $directoryPath',
      );
      AppLogger().debug('[Import] stack: $stackTrace\n$error');
    }
  }

  Future<void> deleteFileIfExists(String? filePath) async {
    if (filePath == null || filePath.isEmpty) {
      return;
    }
    try {
      final file = File(filePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (error, stackTrace) {
      AppLogger().warning('[Import] failed to delete temp file: $filePath');
      AppLogger().debug('[Import] stack: $stackTrace\n$error');
    }
  }

  String _uniqueStagingFileName(String fileName, Set<String> usedNames) {
    if (usedNames.add(fileName)) {
      return fileName;
    }

    final baseName = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var counter = 1;
    while (true) {
      final candidate = '$baseName($counter)$ext';
      if (usedNames.add(candidate)) {
        return candidate;
      }
      counter++;
    }
  }

  /// 扫描目录内所有封面图片（用于 ZIP 手动匹配）。
  Future<List<String>> listImageFilesInDirectory(String directory) async {
    final dir = Directory(directory);
    if (!await dir.exists()) {
      return const [];
    }

    final images = <String>[];
    await for (final entity in dir.list(recursive: true)) {
      if (entity is! File) continue;
      final ext = p.extension(entity.path).toLowerCase().replaceFirst('.', '');
      if (_coverExtensions.contains(ext)) {
        images.add(entity.path);
      }
    }
    images.sort((a, b) => p.basename(a).compareTo(p.basename(b)));
    return images;
  }

  /// 将封面拷贝到导入目录（手动匹配确认时调用）。
  Future<String> copyCoverToImportDir(String sourcePath) async {
    final artifacts = ImportPreparationArtifacts(
      importDirectory: _importDir,
      nativeLibraryPathForTesting: _nativeImportLibraryPath,
    );
    try {
      return await _copyToImportDir(sourcePath, artifacts, 'manual-cover');
    } finally {
      unawaited(artifacts.retainAll());
    }
  }

  Future<ImportExecutionOutcome> importPreview(
    ImportPreview preview, {
    ImportProgressCallback? onProgress,
    List<String>? existingTitles,
    String? password,
    ImportCancellationToken? cancellationToken,
  }) async {
    final cancellation = cancellationToken ?? ImportCancellationToken();
    final artifacts = ImportPreparationArtifacts(
      importDirectory: _importDir,
      nativeLibraryPathForTesting: _nativeImportLibraryPath,
    );
    if (preview.selectedPaths.isEmpty) {
      throw Exception('请先选择需要导入的文件');
    }

    if (!preview.hasSelectedMedia) {
      throw Exception('请至少选择一个音频或视频文件');
    }

    // For ZIP imports: extract now (deferred from preview stage)
    List<String> paths;
    String? tempDir;
    try {
      cancellation.throwIfCancelled();
      if (preview.sourceType == ImportSourceType.zip &&
          preview.extractedDir == null &&
          preview.archivePath != null) {
        final allowedNames = _selectedZipEntryNames(preview);
        // Report extraction phase
        onProgress?.call(-1, 0); // -1 signals "extracting"
        final extracted = await _extractZip(
          preview.archivePath!,
          password: password,
          allowedNames: allowedNames,
          cancellation: cancellation,
        );
        cancellation.throwIfCancelled();
        tempDir = extracted.directory;
        paths = extracted.paths;
      } else {
        paths = preview.selectedPaths;
      }

      final succeeded = <ImportedItem>[];
      final failed = <ImportFailure>[];

      // Categorize all files
      final mediaFiles = <String>[];
      final subtitleFiles = <String>[];
      final coverFiles = <String>[];
      final scriptFiles = <String>[];
      final signalFiles = <String>[];

      for (final filePath in paths) {
        final ext = p.extension(filePath).toLowerCase().replaceFirst('.', '');
        if (ResonanceMediaSupport.audioExtensions.contains(ext) ||
            ResonanceMediaSupport.videoExtensions.contains(ext)) {
          mediaFiles.add(filePath);
        } else if (_subtitleExtensions.contains(ext)) {
          subtitleFiles.add(filePath);
        } else if (_coverExtensions.contains(ext)) {
          coverFiles.add(filePath);
        } else if (_scriptExtensions.contains(ext)) {
          scriptFiles.add(filePath);
        } else if (_signalExtensions.contains(ext)) {
          signalFiles.add(filePath);
        }
      }

      // Track used titles for deduplication
      final usedTitles = <String>{...?existingTitles};

      final remainingSubtitles = List<String>.of(subtitleFiles);
      final remainingCovers = List<String>.of(coverFiles);
      final remainingScripts = List<String>.of(scriptFiles);
      final remainingSignals = List<String>.of(signalFiles);

      AppLogger().debug(
        'Import: ${mediaFiles.length} media, '
        '${subtitleFiles.length} subtitles, '
        '${coverFiles.length} covers',
      );
      for (final s in subtitleFiles) {
        AppLogger().debug(
          '  subtitle: ${p.basename(s)} baseName=${_baseName(s)}',
        );
      }

      for (var i = 0; i < mediaFiles.length; i++) {
        cancellation.throwIfCancelled();
        final mediaPath = mediaFiles[i];
        final itemId = i.toString();
        artifacts.ensureItem(itemId);
        onProgress?.call(i + 1, mediaFiles.length);

        try {
          final rawTitle = _baseName(mediaPath);
          AppLogger().debug('  media[$i]: baseName=$rawTitle');
          final title = _deduplicateTitle(rawTitle, usedTitles);
          usedTitles.add(title);

          final destPath = await _importMediaFile(
            mediaPath,
            rawTitle,
            artifacts,
            itemId,
          );
          cancellation.throwIfCancelled();
          const mediaType = 'audio';

          final matchedSubtitle = _takeBestMatch(
            rawTitle,
            remainingSubtitles,
            _subtitlePriority,
          );
          AppLogger().debug(
            '  match result: subtitle=${matchedSubtitle != null ? p.basename(matchedSubtitle) : "NONE"}'
            ' (remaining=${remainingSubtitles.length})',
          );
          final matchedCover = _takeBestMatch(
            rawTitle,
            remainingCovers,
            _coverPriority,
          );
          final matchedScript = _takeBestMatch(
            rawTitle,
            remainingScripts,
            _scriptPriority,
          );
          final matchedSignal = _takeBestMatch(
            rawTitle,
            remainingSignals,
            null,
          );

          String? subtitleDest;
          String? coverDest;
          String? scriptDest;
          String? signalDest;

          if (matchedSubtitle != null) {
            subtitleDest = await _copyToImportDir(
              matchedSubtitle,
              artifacts,
              itemId,
            );
            cancellation.throwIfCancelled();
          }
          if (matchedCover != null) {
            // Keep the ZIP-temp source until the manual cover-match stage has
            // collected every candidate image. Other resources can be moved
            // immediately, but moving this file here would make the later
            // directory scan empty and skip the cover-selection page.
            coverDest = await _copyToImportDir(
              matchedCover,
              artifacts,
              itemId,
              preserveSource: true,
            );
            cancellation.throwIfCancelled();
          } else {
            coverDest = await _extractEmbeddedCoverIfAvailable(
              audioPath: destPath,
              rawTitle: rawTitle,
              artifacts: artifacts,
              itemId: itemId,
            );
            cancellation.throwIfCancelled();
          }
          if (matchedScript != null) {
            scriptDest = await _copyToImportDir(
              matchedScript,
              artifacts,
              itemId,
            );
            cancellation.throwIfCancelled();
          }
          if (matchedSignal != null) {
            signalDest = await _copyToImportDir(
              matchedSignal,
              artifacts,
              itemId,
            );
            cancellation.throwIfCancelled();
          }

          // Try to read audio duration
          String? artist;
          String? album;
          int durationMs = 0;
          try {
            durationMs = await _mediaDurationResolver(destPath);
            cancellation.throwIfCancelled();
          } catch (error) {
            if (error is ImportCancelledException) rethrow;
            throw Exception(_normalizeMediaProbeError(error, destPath));
          }

          final embeddedMetadata = await _extractEmbeddedMetadataIfAvailable(
            audioPath: destPath,
          );
          cancellation.throwIfCancelled();
          artist = embeddedMetadata?.artist;
          album = embeddedMetadata?.album;

          if (subtitleDest == null) {
            final embeddedLyrics = await _extractEmbeddedLyricsIfAvailable(
              audioPath: destPath,
            );
            cancellation.throwIfCancelled();
            if (embeddedLyrics?.timedLyrics != null) {
              subtitleDest = await _writeGeneratedTextResource(
                rawTitle: rawTitle,
                suffix: '_embedded_lyrics',
                extension: '.lrc',
                content: embeddedLyrics!.timedLyrics!,
                artifacts: artifacts,
                itemId: itemId,
              );
            } else if (scriptDest == null &&
                embeddedLyrics?.plainLyrics != null) {
              scriptDest = await _writeGeneratedTextResource(
                rawTitle: rawTitle,
                suffix: '_embedded_lyrics',
                extension: '.txt',
                content: embeddedLyrics!.plainLyrics!,
                artifacts: artifacts,
                itemId: itemId,
              );
            }
            cancellation.throwIfCancelled();
          }

          // LRC metadata tags are a fallback only. We don't override the
          // preserved filename-based title, and we only fill missing artist data.
          if (artist == null && matchedSubtitle != null) {
            try {
              final subExt = p.extension(matchedSubtitle).toLowerCase();
              if (subExt == '.lrc') {
                final lrcContent =
                    await File(subtitleDest ?? matchedSubtitle).readAsString();
                final arMatch = RegExp(r'\[ar:(.+?)\]').firstMatch(lrcContent);
                if (arMatch != null) {
                  artist = arMatch.group(1)?.trim();
                }
              }
            } catch (_) {}
          }

          succeeded.add(
            ImportedItem(
              title: title,
              filePath: destPath,
              coverPath: coverDest,
              subtitlePath: subtitleDest,
              scriptPath: scriptDest,
              signalPath: signalDest,
              artist: artist,
              album: album,
              durationMs: durationMs,
              mediaType: mediaType,
            ),
          );
        } catch (e) {
          if (e is ImportCancelledException) rethrow;
          try {
            await artifacts.cleanupItem(itemId);
          } catch (cleanupError, stackTrace) {
            AppLogger().warning(
              '[Import] item cleanup deferred: $cleanupError',
            );
            AppLogger().debug('[Import] cleanup stack: $stackTrace');
          }
          failed.add(
            ImportFailure(
              fileName: p.basename(mediaPath),
              reason: _normalizeError(e),
            ),
          );
        }
      }

      AppLogger().info(
        'Import complete: ${succeeded.length} succeeded, ${failed.length} failed',
      );

      // ZIP：扫描解压目录内全部封面图；文件导入：取本次选中路径中的封面图。
      final coverMatchImagePaths =
          preview.sourceType == ImportSourceType.zip
              ? (tempDir != null
                  ? await listImageFilesInDirectory(tempDir)
                  : const <String>[])
              : _collectCoverImagePaths(paths);

      cancellation.throwIfCancelled();

      return ImportExecutionOutcome(
        result: ImportResult(succeeded: succeeded, failed: failed),
        zipExtractedDir: tempDir,
        coverMatchImagePaths: coverMatchImagePaths,
        preparationArtifacts: artifacts,
      );
    } catch (error) {
      await deleteDirectoryIfExists(tempDir);
      // No item has entered persistence while this service is preparing the
      // batch. Closed owned files can be recovered on cancellation too.
      for (final item in artifacts.inventory.items) {
        try {
          await artifacts.cleanupItem(item.itemId);
        } catch (_) {
          // Preserve unconfirmed files for the initialization scan.
        }
      }
      unawaited(artifacts.retainAll());
      rethrow;
    }
  }

  Set<String> _selectedZipEntryNames(ImportPreview preview) {
    final selectedNames =
        preview.selectedItems.map((item) => item.path).toSet();
    final matchedResourceNames = <String>{};
    for (final item in preview.items) {
      if (!item.isMedia && item.selectable && item.matchedTo != null) {
        final matchedMediaSelected = preview.selectedMediaItems.any(
          (media) => media.name == item.matchedTo,
        );
        if (matchedMediaSelected) {
          matchedResourceNames.add(item.path);
        }
      }
    }
    return {...selectedNames, ...matchedResourceNames};
  }

  List<String> _collectCoverImagePaths(List<String> paths) {
    final images = paths
        .where((filePath) {
          final ext = p.extension(filePath).toLowerCase().replaceFirst('.', '');
          return _coverExtensions.contains(ext);
        })
        .toList(growable: false);
    images.sort((a, b) => p.basename(a).compareTo(p.basename(b)));
    return images;
  }

  /// Deduplicate title by appending numeric suffix.
  /// e.g. "file" → "file", "file" → "file1", "file" → "file2"
  String _deduplicateTitle(String title, Set<String> usedTitles) {
    if (!usedTitles.contains(title)) return title;

    var counter = 1;
    while (usedTitles.contains('$title$counter')) {
      counter++;
    }
    return '$title$counter';
  }

  String? _takeBestMatch(
    String mediaBaseName,
    List<String> candidates,
    List<String>? extensionPriority,
  ) {
    final matches = <({String path, int rulePriority, int extensionRank})>[];

    for (var index = 0; index < candidates.length; index++) {
      final candidate = candidates[index];
      final candidateBaseName = _resourceBaseName(candidate);
      final rulePriority = _matchRulePriority(mediaBaseName, candidateBaseName);
      if (rulePriority == null) continue;

      final extension = p
          .extension(candidate)
          .toLowerCase()
          .replaceFirst('.', '');
      final extensionRank =
          extensionPriority == null ? 0 : extensionPriority.indexOf(extension);

      matches.add((
        path: candidate,
        rulePriority: rulePriority,
        extensionRank: extensionRank == -1 ? 999 : extensionRank,
      ));
    }

    if (matches.isEmpty) {
      return null;
    }

    matches.sort((a, b) {
      final byRule = a.rulePriority.compareTo(b.rulePriority);
      if (byRule != 0) return byRule;

      final byExtension = a.extensionRank.compareTo(b.extensionRank);
      if (byExtension != 0) return byExtension;

      final byFileName = p.basename(a.path).compareTo(p.basename(b.path));
      if (byFileName != 0) return byFileName;

      return a.path.compareTo(b.path);
    });

    return matches.first.path;
  }

  @visibleForTesting
  String? selectAutomaticResourceMatch({
    required String mediaBaseName,
    required List<String> candidates,
    List<String>? extensionPriority,
  }) => _takeBestMatch(mediaBaseName, candidates, extensionPriority);

  String _baseName(String path) {
    var name = p.basenameWithoutExtension(path);
    // Strip additional known media extensions (e.g. "song.wav.vtt" → "song")
    final knownExts = {
      ...ResonanceMediaSupport.audioExtensions,
      ...ResonanceMediaSupport.videoExtensions,
    };
    final trailing = p.extension(name).toLowerCase().replaceFirst('.', '');
    if (knownExts.contains(trailing)) {
      name = p.withoutExtension(name);
    }
    return name;
  }

  String _resourceBaseName(String path) => p.basenameWithoutExtension(path);

  Future<String> _importMediaFile(
    String mediaPath,
    String rawTitle,
    ImportPreparationArtifacts artifacts,
    String itemId,
  ) async {
    final ext = p.extension(mediaPath).toLowerCase().replaceFirst('.', '');
    if (ResonanceMediaSupport.videoExtensions.contains(ext)) {
      final fileLen = await File(mediaPath).length();
      AppLogger().info(
        '[Import] extracting audio from video: $ext, '
        'size=${fileLen}B, path=$mediaPath',
      );
      // Native extraction now decides the real output container by audio codec.
      final suggestedOutputPath = await _reserveImportPath('$rawTitle.m4a');
      artifacts.candidate(
        itemId,
        suggestedOutputPath,
        'Native video output is unconfirmed',
      );
      final extractedPath = await _mediaExtractionBridge.extractAudio(
        inputPath: mediaPath,
        outputPath: suggestedOutputPath,
      );
      if (extractedPath != suggestedOutputPath) {
        artifacts.candidate(
          itemId,
          extractedPath,
          'Native video output is unconfirmed',
        );
      }
      await ResonanceMediaSupport.ensureLikelyPlayableMediaFile(
        extractedPath,
        label: '提取后的音频文件',
      );
      return extractedPath;
    }

    final copiedPath = await _copyToImportDir(mediaPath, artifacts, itemId);
    await ResonanceMediaSupport.ensureLikelyPlayableMediaFile(
      copiedPath,
      label: '导入后的音频文件',
    );
    return copiedPath;
  }

  Future<String> _copyToImportDir(
    String sourcePath,
    ImportPreparationArtifacts artifacts,
    String itemId, {
    bool preserveSource = false,
  }) async {
    final fileName = p.basename(sourcePath);
    final directory = Directory(_importDir);
    if (!await directory.exists()) await directory.create(recursive: true);
    if (!preserveSource &&
        ImportTempArtifacts.isUnderManagedImportTemp(sourcePath)) {
      var renameFailed = false;
      for (var attempt = 0; attempt <= 100; attempt++) {
        final destPath = p.join(
          _importDir,
          _importTargetName(fileName, attempt),
        );
        final reservation = ImportTargetOccupancy.instance.tryReserve(
          importsRoot: artifacts.importsRoot,
          targetPath: p.absolute(destPath),
        );
        if (reservation == null) continue;
        try {
          if (await File(destPath).exists()) continue;
          try {
            await File(sourcePath).rename(destPath);
            artifacts.candidate(
              itemId,
              destPath,
              'Rename ownership is unconfirmed',
            );
            return destPath;
          } catch (_) {
            artifacts.candidate(
              itemId,
              destPath,
              'Rename outcome is unconfirmed',
            );
            if (!await File(sourcePath).exists()) rethrow;
            renameFailed = true;
            break;
          }
        } finally {
          reservation.release();
        }
      }
      if (!renameFailed) throw StateError('File name conflict limit exceeded');
    }

    final destPath = await artifacts.writeStream(
      itemId: itemId,
      parent: _importDir,
      nameForAttempt: (attempt) => _importTargetName(fileName, attempt),
      openStream: () => File(sourcePath).openRead(),
    );
    if (!preserveSource &&
        ImportTempArtifacts.isUnderManagedImportTemp(sourcePath)) {
      await deleteFileIfExists(sourcePath);
    }
    return destPath;
  }

  Future<String?> _extractEmbeddedCoverIfAvailable({
    required String audioPath,
    required String rawTitle,
    required ImportPreparationArtifacts artifacts,
    required String itemId,
  }) async {
    try {
      final suggestedOutputPath = await _reserveImportPath(
        '${rawTitle}_cover.jpg',
      );
      artifacts.candidate(
        itemId,
        suggestedOutputPath,
        'Native artwork output is unconfirmed',
      );
      final actual = await _audioArtworkBridge.extractEmbeddedArtwork(
        inputPath: audioPath,
        outputPath: suggestedOutputPath,
      );
      if (actual != null && actual != suggestedOutputPath) {
        artifacts.candidate(
          itemId,
          actual,
          'Native artwork output is unconfirmed',
        );
      }
      return actual;
    } catch (error, stackTrace) {
      AppLogger().warning(
        'Failed to extract embedded artwork for $audioPath: $error\n$stackTrace',
      );
      return null;
    }
  }

  Future<AudioEmbeddedMetadata?> _extractEmbeddedMetadataIfAvailable({
    required String audioPath,
  }) async {
    try {
      return await _audioMetadataBridge.extractEmbeddedMetadata(
        inputPath: audioPath,
      );
    } catch (error, stackTrace) {
      AppLogger().warning(
        'Failed to extract embedded metadata for $audioPath: $error\n$stackTrace',
      );
      return null;
    }
  }

  Future<EmbeddedLyricsData?> _extractEmbeddedLyricsIfAvailable({
    required String audioPath,
  }) async {
    try {
      return await _audioEmbeddedLyricsExtractor.extract(inputPath: audioPath);
    } catch (error, stackTrace) {
      AppLogger().warning(
        'Failed to extract embedded lyrics for $audioPath: $error\n$stackTrace',
      );
      return null;
    }
  }

  Future<String> _writeGeneratedTextResource({
    required String rawTitle,
    required String suffix,
    required String extension,
    required String content,
    required ImportPreparationArtifacts artifacts,
    required String itemId,
  }) async {
    final fileName = '$rawTitle$suffix$extension';
    return artifacts.writeBytes(
      itemId: itemId,
      parent: _importDir,
      nameForAttempt: (attempt) => _importTargetName(fileName, attempt),
      bytes: utf8.encode(
        content.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim(),
      ),
    );
  }

  String _importTargetName(String fileName, int attempt) =>
      attempt == 0
          ? fileName
          : '${p.basenameWithoutExtension(fileName)}($attempt)${p.extension(fileName)}';

  Future<void> _copyFileWithRetry(String sourcePath, String destPath) async {
    final sourceFile = File(sourcePath);
    final destFile = File(destPath);

    await ResonanceMediaSupport.runWithPendingFsRetry(() async {
      if (await destFile.exists()) {
        await destFile.delete();
      }

      final sink = destFile.openWrite();
      try {
        await sink.addStream(sourceFile.openRead());
      } finally {
        await sink.close();
      }
    });
  }

  Future<String> _reserveImportPath(String fileName) async {
    var destPath = p.join(_importDir, fileName);
    final destFile = File(destPath);

    if (!await destFile.parent.exists()) {
      await destFile.parent.create(recursive: true);
    }

    if (!await destFile.exists()) {
      return destPath;
    }

    final baseName = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var counter = 1;
    const maxAttempts = 100;

    do {
      destPath = p.join(_importDir, '$baseName($counter)$ext');
      counter++;
    } while (await File(destPath).exists() && counter <= maxAttempts);

    if (counter > maxAttempts && await File(destPath).exists()) {
      throw Exception('文件名冲突次数超过上限: $fileName');
    }

    return destPath;
  }

  Future<({String directory, List<String> paths})> _extractZip(
    String zipPath, {
    String? password,
    required Set<String> allowedNames,
    required ImportCancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    final extractDir = await Directory.systemTemp.createTemp(
      ImportTempArtifacts.zipExtractPrefix,
    );

    try {
      _onZipExtractionDirectoryCreated?.call(extractDir.path);
      cancellation.throwIfCancelled();
      return await _extractZipInto(
        extractDir,
        zipPath,
        password: password,
        allowedNames: allowedNames,
        cancellation: cancellation,
      );
    } catch (_) {
      // Clean up temp directory on any failure to avoid disk leaks.
      try {
        await extractDir.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
  }

  Future<({String directory, List<String> paths})> _extractZipInto(
    Directory extractDir,
    String zipPath, {
    String? password,
    required Set<String> allowedNames,
    required ImportCancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    // Pre-check: warn if free disk space is dangerously low
    final zipSize = await File(zipPath).length();
    final stat = await FileStat.stat(extractDir.path);
    // Heuristic: assume ~2x expansion ratio; if we can't stat, skip check
    if (stat.type != FileSystemEntityType.notFound) {
      try {
        final tempDir = extractDir.path;
        final df = await Process.run('df', ['-k', tempDir]);
        if (df.exitCode == 0) {
          final lines = (df.stdout as String).trim().split('\n');
          if (lines.length >= 2) {
            final parts = lines.last.split(RegExp(r'\s+'));
            if (parts.length >= 4) {
              final freeKb = int.tryParse(parts[3]) ?? 0;
              final freeBytes = freeKb * 1024;
              if (freeBytes > 0 && freeBytes < zipSize * 2) {
                throw Exception('设备存储空间不足，请清理后重试');
              }
            }
          }
        }
      } catch (e) {
        if (e is Exception && e.toString().contains('存储空间不足')) {
          rethrow;
        }
        // df failed — skip check, proceed with extraction
      }
    }

    // Phase 1: read central directory to get file metadata (names, offsets).
    // Use a dedicated stream that is closed before extraction begins so that
    // the scan I/O does not interfere with per-entry extraction I/O.
    final List<ZipFileHeader> headers;
    try {
      final scanStream = InputFileStream(zipPath);
      try {
        final directory = ZipDirectory();
        directory.read(scanStream, password: password);

        if (directory.fileHeaders.isEmpty) {
          throw Exception('压缩包为空或密码错误');
        }

        headers =
            directory.fileHeaders
                .where((h) => !h.filename.endsWith('/'))
                .where((h) => !_isHiddenEntry(h.filename))
                .toList();
      } finally {
        scanStream.close();
      }
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('filter') ||
          msg.contains('bad data') ||
          msg.contains('password') ||
          msg.contains('encrypted')) {
        if (password == null || password.isEmpty) {
          throw Exception('该压缩包可能有密码保护，请输入密码后重试');
        }
        throw Exception('密码错误或压缩包损坏，请检查密码后重试');
      }
      rethrow;
    }

    if (headers.isEmpty) {
      throw Exception('压缩包为空或密码错误');
    }

    // Resolve names on the UI isolate because filename repair can use a
    // platform charset converter. Only selected entries are then handed to
    // the worker isolate for the CPU-heavy read/decrypt/decompress work.
    final outputPathsByOffset = <int, String>{};
    for (final header in headers) {
      final repairedName = await _repairZipEntryName(header.filename);
      if (!allowedNames.contains(repairedName)) {
        continue;
      }
      outputPathsByOffset[header.localHeaderOffset] = p.join(
        extractDir.path,
        repairedName,
      );
    }

    final extractedPaths = await _runZipWorker(
      zipPath: zipPath,
      password: password,
      outputPathsByOffset: outputPathsByOffset,
      cancellation: cancellation,
    );

    if (extractedPaths.isEmpty) {
      throw Exception('压缩包为空或密码错误');
    }

    return (directory: extractDir.path, paths: extractedPaths);
  }

  Future<List<String>> _runZipWorker({
    required String zipPath,
    required String? password,
    required Map<int, String> outputPathsByOffset,
    required ImportCancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    final resultPort = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final completion = Completer<List<String>>();
    final workerExited = Completer<void>();
    final worker = _ActiveZipWorker();
    _activeZipWorker = worker;
    var workerSpawned = false;

    late final StreamSubscription<Object?> resultSubscription;
    late final StreamSubscription<Object?> errorSubscription;
    late final StreamSubscription<Object?> exitSubscription;
    void closePorts() {
      resultSubscription.cancel();
      errorSubscription.cancel();
      exitSubscription.cancel();
      resultPort.close();
      errorPort.close();
      exitPort.close();
    }

    resultSubscription = resultPort.listen((message) {
      if (completion.isCompleted) return;
      if (message is List) {
        completion.complete(message.cast<String>());
      } else if (message is Map && message['error'] != null) {
        completion.completeError(Exception('ZIP 解压失败: ${message['error']}'));
      } else {
        completion.completeError(Exception('ZIP 解压 worker 返回了无效结果'));
      }
    });
    errorSubscription = errorPort.listen((message) {
      if (!completion.isCompleted) {
        completion.completeError(Exception('ZIP 解压失败: $message'));
      }
    });
    exitSubscription = exitPort.listen((_) {
      if (!workerExited.isCompleted) {
        workerExited.complete();
      }
      if (completion.isCompleted) return;
      if (worker.isCancelled) {
        completion.completeError(const ImportCancelledException());
        return;
      }
      // Result and exit use different ports. Give an already-sent result
      // message one event-loop turn to arrive before treating the exit as an
      // unexpected worker failure.
      Future<void>.delayed(Duration.zero, () {
        if (!completion.isCompleted) {
          completion.completeError(Exception('ZIP 解压 worker 意外退出'));
        }
      });
    });

    try {
      worker.isolate = await Isolate.spawn<Map<String, Object?>>(
        _zipWorkerEntrypoint,
        {
          'resultPort': resultPort.sendPort,
          'zipPath': zipPath,
          'password': password,
          'outputPathsByOffset': outputPathsByOffset,
        },
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
      workerSpawned = true;
      _onZipWorkerStarted?.call();
      if (cancellation.isCancelled) worker.cancel();
      // A result message can arrive before the worker isolate has fully
      // exited. Wait for onExit before returning so the caller cannot remove
      // the extraction directory while the worker is still able to create a
      // late output path.
      try {
        return await completion.future;
      } finally {
        await workerExited.future;
      }
    } finally {
      // Isolate.spawn can fail before an onExit event exists. In that case
      // there is no worker to wait for and _extractZip will clean its temp dir.
      if (!workerSpawned && !workerExited.isCompleted) {
        workerExited.complete();
      }
      if (identical(_activeZipWorker, worker)) {
        _activeZipWorker = null;
      }
      closePorts();
    }
  }

  ImportPreview _buildPreview(
    List<String> paths, {
    required ImportSourceType sourceType,
    String? archivePath,
    String? extractedDir,
    bool requiresZipPassword = false,
  }) {
    var items =
        paths.map((filePath) {
          final type = _classifyFile(filePath);
          final selectable = type != ImportPreviewItemType.unsupported;
          final name =
              extractedDir == null
                  ? p.basename(filePath)
                  : p.relative(filePath, from: extractedDir);

          return ImportPreviewItem(
            path: filePath,
            name: name,
            type: type,
            selected: selectable,
            selectable: selectable,
          );
        }).toList();

    // Pre-match subtitles/covers/scripts to media files for preview display
    items = _matchPreviewItems(items);

    return ImportPreview(
      sourceType: sourceType,
      items: items,
      archivePath: archivePath,
      extractedDir: extractedDir,
      requiresZipPassword: requiresZipPassword,
    );
  }

  List<ImportPreviewItem> _matchPreviewItems(List<ImportPreviewItem> items) {
    final mediaItems = items.where((item) => item.isMedia).toList();
    if (mediaItems.isEmpty) return items;

    final mediaBaseNames =
        mediaItems.map((item) => _baseName(item.path)).toList();

    return items.map((item) {
      if (item.isMedia || item.type == ImportPreviewItemType.unsupported) {
        return item;
      }
      final itemBaseName = _resourceBaseName(item.path);
      int? bestPriority;
      int bestIndex = -1;
      for (var i = 0; i < mediaBaseNames.length; i++) {
        final priority = _matchRulePriority(mediaBaseNames[i], itemBaseName);
        if (priority != null &&
            (bestPriority == null || priority < bestPriority)) {
          bestPriority = priority;
          bestIndex = i;
        }
      }
      if (bestIndex >= 0) {
        return item.copyWith(matchedTo: mediaItems[bestIndex].name);
      }
      return item;
    }).toList();
  }

  ImportPreviewItemType _classifyFile(String path) {
    final ext = p.extension(path).toLowerCase().replaceFirst('.', '');
    if (ResonanceMediaSupport.audioExtensions.contains(ext)) {
      return ImportPreviewItemType.audio;
    }
    if (ResonanceMediaSupport.videoExtensions.contains(ext)) {
      return ImportPreviewItemType.video;
    }
    if (_subtitleExtensions.contains(ext)) {
      return ImportPreviewItemType.subtitle;
    }
    if (_coverExtensions.contains(ext)) {
      return ImportPreviewItemType.cover;
    }
    if (_scriptExtensions.contains(ext)) {
      return ImportPreviewItemType.script;
    }
    if (_signalExtensions.contains(ext)) {
      return ImportPreviewItemType.signal;
    }
    return ImportPreviewItemType.unsupported;
  }

  /// On Android, FilePicker copies files to cache, so paths may differ even
  /// when the user selected from one directory. We only enforce this check
  /// when paths clearly come from different real directories (non-cache paths).
  bool _isSingleDirectorySelection(List<String> paths) {
    if (paths.length <= 1) return true;

    final parentDirectories =
        paths.map((path) => p.normalize(p.dirname(path))).toSet();

    // If all files share the same parent, pass.
    if (parentDirectories.length <= 1) return true;

    // On Android, FilePicker caches files under the app cache directory.
    // Different picker invocations or content providers may use different
    // cache sub-paths. Allow this case.
    final allCacheOrPicker = parentDirectories.every(
      (dir) => dir.contains('cache') || dir.contains('file_picker'),
    );
    if (allCacheOrPicker) return true;

    // Otherwise, genuinely different directories.
    return false;
  }

  int? _matchRulePriority(String mediaBaseName, String candidateBaseName) {
    if (candidateBaseName == mediaBaseName) {
      return 0;
    }

    if (candidateBaseName.startsWith(mediaBaseName)) {
      return 1;
    }

    final mediaFirstSegment = mediaBaseName.split('.').first;
    final candidateFirstSegment = candidateBaseName.split('.').first;
    if (candidateFirstSegment == mediaFirstSegment) {
      return 2;
    }

    return null;
  }

  String _normalizeError(Object error) {
    if (error is FileSystemException &&
        ResonanceMediaSupport.isPendingFsOperation(error)) {
      return '文件正在被系统读取，请稍后重试';
    }

    final message = '$error'.trim();
    if (message.startsWith('FileSystemException: ')) {
      return message.substring('FileSystemException: '.length);
    }
    if (message.startsWith('Exception: ')) {
      return message.substring('Exception: '.length);
    }
    if (message.startsWith('Unsupported operation: ')) {
      return message.substring('Unsupported operation: '.length);
    }
    return message;
  }

  /// 判断 ZIP 条目是否为隐藏文件（macOS resource fork、.DS_Store 等）。
  bool _isHiddenEntry(String filename) {
    final name = filename.replaceAll('\\', '/');
    // 文件名本身以 . 开头（如 .DS_Store）或路径中某段以 . 开头（如 __MACOSX/._xxx）
    final segments = name.split('/');
    return segments.any((s) => s.startsWith('.')) || name.contains('__MACOSX');
  }

  Future<String> _repairZipEntryName(String rawName) async {
    final normalized = rawName.replaceAll('\\', '/');

    // 纯 ASCII 不会乱码，跳过修复。
    if (!normalized.codeUnits.any((c) => c > 127)) return normalized;

    // 1. CP437 → UTF-8（常见于 Windows 中文 ZIP）
    final repairedUtf8 = _tryDecodeCp437AsUtf8(normalized);
    if (repairedUtf8 != null &&
        _isRepairBetter(original: normalized, repaired: repairedUtf8)) {
      return repairedUtf8;
    }

    // 2. Latin-1 → Shift-JIS（日文 Windows ZIP）
    final repairedShiftJis = await _tryReinterpretAsCharset(
      normalized,
      'Shift_JIS',
    );
    if (repairedShiftJis != null &&
        _isRepairBetter(original: normalized, repaired: repairedShiftJis)) {
      return repairedShiftJis;
    }

    // 3. Latin-1 → GBK（简体中文 Windows ZIP，非 CP437 情况）
    final repairedGbk = _tryReinterpretAsSync(
      normalized,
      const GbkCodec(allowInvalid: false),
    );
    if (repairedGbk != null &&
        _isRepairBetter(original: normalized, repaired: repairedGbk)) {
      return repairedGbk;
    }

    return normalized;
  }

  /// archive 包对未标记 UTF-8 的 ZIP 条目名默认回退到 Latin-1 解码，
  /// 导致 Shift-JIS / GBK 等编码的文件名变成乱码。
  /// 此方法将 Latin-1 字符串还原为原始字节，再用指定字符集重新解码（async，平台原生 API）。
  Future<String?> _tryReinterpretAsCharset(String value, String charset) async {
    try {
      final bytes = Uint8List.fromList(value.codeUnits);
      final decoded = await CharsetConverter.decode(charset, bytes);
      return decoded;
    } catch (_) {
      return null;
    }
  }

  /// 同步版本的编码重解释，用于 enough_convert 支持的编码（如 GBK）。
  String? _tryReinterpretAsSync(String value, Encoding codec) {
    try {
      final bytes = value.codeUnits;
      return codec.decode(bytes);
    } catch (_) {
      return null;
    }
  }

  String? _tryDecodeCp437AsUtf8(String value) {
    final bytes = <int>[];

    for (final rune in value.runes) {
      if (rune >= 0 && rune < 128) {
        bytes.add(rune);
        continue;
      }

      final char = String.fromCharCode(rune);
      final index = _cp437ExtendedChars.indexOf(char);
      if (index < 0) {
        return null;
      }
      bytes.add(128 + index);
    }

    try {
      return utf8.decode(bytes, allowMalformed: false);
    } catch (_) {
      return null;
    }
  }

  bool _isRepairBetter({required String original, required String repaired}) {
    if (original == repaired) {
      return false;
    }

    return _nameReadabilityScore(repaired) >
        _nameReadabilityScore(original) + 2;
  }

  int _nameReadabilityScore(String value) {
    var score = 0;

    for (final rune in value.runes) {
      if (_isCjkRune(rune)) {
        score += 3;
        continue;
      }

      if (rune >= 0x20 && rune <= 0x7E) {
        score += 1;
        continue;
      }

      final char = String.fromCharCode(rune);
      if (_cp437ExtendedChars.contains(char)) {
        score -= 1;
      }
    }

    return score;
  }

  bool _isCjkRune(int rune) {
    return (rune >= 0x4E00 && rune <= 0x9FFF) || // CJK Unified Ideographs
        (rune >= 0x3400 && rune <= 0x4DBF) || // CJK Extension A
        (rune >= 0xF900 && rune <= 0xFAFF) || // CJK Compatibility Ideographs
        (rune >= 0x3040 && rune <= 0x309F) || // Hiragana
        (rune >= 0x30A0 && rune <= 0x30FF) || // Katakana
        (rune >= 0xFF65 && rune <= 0xFF9F) || // Half-width Katakana
        (rune >= 0x3000 && rune <= 0x303F); // CJK Symbols & Punctuation
  }

  String _normalizeMediaProbeError(Object error, String path) {
    final raw = '$error'.trim();
    if (raw.startsWith('Exception: ')) {
      return raw.substring('Exception: '.length);
    }

    if (error is PlayerInterruptedException) {
      return '音频导入被中断，请重新导入：${p.basename(path)}';
    }

    if (error is PlayerException) {
      return '音频加载失败，请检查文件格式或重新导入：${p.basename(path)}';
    }

    if (error is PlatformException || error is FileSystemException) {
      return '媒体文件读取失败，请检查文件是否完整：${p.basename(path)}';
    }

    return '当前音频无法播放，请检查文件格式后重试';
  }

  Set<String> get subtitleExtensions => _subtitleExtensions;

  Set<String> get coverExtensions => _coverExtensions;

  Set<String> get scriptExtensions => _scriptExtensions;

  Set<String> get signalExtensions => _signalExtensions;
}

class _ActiveZipWorker {
  _ActiveZipWorker();

  Isolate? isolate;
  bool isCancelled = false;

  void cancel() {
    isCancelled = true;
    isolate?.kill(priority: Isolate.immediate);
  }
}

/// Runs outside the UI isolate. The archive package's ZIP decoding APIs are
/// synchronous, so keeping all of the entry reads and decompression here is
/// essential to prevent large selected files from blocking rendering.
void _zipWorkerEntrypoint(Map<String, Object?> request) {
  final resultPort = request['resultPort']! as SendPort;
  try {
    final outputPathsByOffset = Map<int, String>.from(
      request['outputPathsByOffset']! as Map,
    );
    final paths = _extractZipEntriesInWorker(
      zipPath: request['zipPath']! as String,
      password: request['password'] as String?,
      outputPathsByOffset: outputPathsByOffset,
    );
    resultPort.send(paths);
  } catch (error) {
    resultPort.send({'error': '$error'});
  }
}

List<String> _extractZipEntriesInWorker({
  required String zipPath,
  required String? password,
  required Map<int, String> outputPathsByOffset,
}) {
  final directoryStream = InputFileStream(zipPath);
  final ZipDirectory directory;
  try {
    directory = ZipDirectory()..read(directoryStream);
  } finally {
    directoryStream.close();
  }

  final headersByOffset = <int, ZipFileHeader>{
    for (final header in directory.fileHeaders)
      header.localHeaderOffset: header,
  };
  final extractedPaths = <String>[];

  for (final task in outputPathsByOffset.entries) {
    final header = headersByOffset[task.key];
    if (header == null) continue;

    final outPath = task.value;
    try {
      File(outPath).parent.createSync(recursive: true);
      _extractZipEntryStreaming(
        zipPath: zipPath,
        header: header,
        password: password,
        outputPath: outPath,
      );

      final outFile = File(outPath);
      if (outFile.lengthSync() <= 0) {
        outFile.deleteSync();
        continue;
      }
      extractedPaths.add(outPath);
    } on OutOfMemoryError {
      _deleteWorkerPartialFile(outPath);
    } catch (_) {
      _deleteWorkerPartialFile(outPath);
    }
  }

  return extractedPaths;
}

/// Extracts non-encrypted entries directly from a bounded file view. Unlike
/// [ZipFile.read], this never creates an in-memory copy of compressed data:
/// the archive zlib decoder consumes the file in 1 KiB chunks and writes to
/// [OutputFileStream]'s bounded buffer.
void _extractZipEntryStreaming({
  required String zipPath,
  required ZipFileHeader header,
  required String? password,
  required String outputPath,
}) {
  if (header.generalPurposeBitFlag & 0x1 != 0) {
    final aesDetails = _zipAesDetails(header);
    if (password != null && password.isNotEmpty && aesDetails != null) {
      _extractAesEntryStreaming(
        zipPath: zipPath,
        header: header,
        password: password,
        outputPath: outputPath,
        details: aesDetails,
      );
      return;
    }
    if (password != null && password.isNotEmpty && aesDetails == null) {
      _extractZipCryptoEntryStreaming(
        zipPath: zipPath,
        header: header,
        password: password,
        outputPath: outputPath,
      );
      return;
    }
    // Encrypted entries need a streaming cipher adapter as well as a bounded
    // compressed-data view. Until that adapter is installed, retain archive's
    // compatible decryptor rather than silently corrupting password ZIPs.
    final entryStream = InputFileStream(zipPath);
    try {
      entryStream.setPosition(header.localHeaderOffset);
      final zipFile = ZipFile(header);
      zipFile.read(entryStream, password: password);
      final outStream = OutputFileStream(outputPath);
      try {
        zipFile.decompress(outStream);
      } finally {
        outStream.closeSync();
      }
    } finally {
      entryStream.closeSync();
    }
    return;
  }

  final entryStream = InputFileStream(zipPath);
  try {
    // Local file header: signature (4), then 22 bytes before filename/extra
    // lengths. The central-directory header supplies the authoritative sizes,
    // including ZIP64 entries.
    entryStream.setPosition(header.localHeaderOffset + 26);
    final filenameLength = entryStream.readUint16();
    final extraLength = entryStream.readUint16();
    entryStream.skip(filenameLength + extraLength);
    final compressedData = entryStream.subset(
      position: entryStream.position,
      length: header.compressedSize,
    );
    final outStream = OutputFileStream(outputPath);
    try {
      switch (header.compressionMethod) {
        case 0:
          outStream.writeStream(compressedData);
        case 8:
          const ZLibDecoder().decodeStream(
            compressedData,
            outStream,
            raw: true,
          );
        case 12:
          BZip2Decoder().decodeStream(compressedData, outStream);
        default:
          throw UnsupportedError('不支持的 ZIP 压缩方式: ${header.compressionMethod}');
      }
    } finally {
      outStream.closeSync();
    }
  } finally {
    entryStream.closeSync();
  }
}

_ZipAesDetails? _zipAesDetails(ZipFileHeader header) {
  final extra = header.extraField;
  if (extra == null) return null;
  for (var index = 0; index + 4 <= extra.length;) {
    final id = extra[index] | (extra[index + 1] << 8);
    final length = extra[index + 2] | (extra[index + 3] << 8);
    if (id == 0x9901 && length >= 7) {
      return _ZipAesDetails(
        strength: extra[index + 8],
        compressionMethod: extra[index + 9] | (extra[index + 10] << 8),
      );
    }
    index += 4 + length;
  }
  return null;
}

class _ZipAesDetails {
  const _ZipAesDetails({
    required this.strength,
    required this.compressionMethod,
  });

  final int strength;
  final int compressionMethod;
}

void _decodeZipCompressedData(
  InputStream input,
  OutputFileStream output,
  int compressionMethod,
) {
  switch (compressionMethod) {
    case 0:
      output.writeStream(input);
    case 8:
      const ZLibDecoder().decodeStream(input, output, raw: true);
    case 12:
      BZip2Decoder().decodeStream(input, output);
    default:
      throw UnsupportedError('不支持的 ZIP 压缩方式: $compressionMethod');
  }
}

void _extractAesEntryStreaming({
  required String zipPath,
  required ZipFileHeader header,
  required String password,
  required String outputPath,
  required _ZipAesDetails details,
}) {
  final source = InputFileStream(zipPath);
  final saltLength = switch (details.strength) {
    1 => 8,
    2 => 12,
    _ => 16,
  };
  final keyLength = switch (details.strength) {
    1 => 16,
    2 => 24,
    _ => 32,
  };
  final compressedPath = '$outputPath.compressed';
  try {
    source.setPosition(header.localHeaderOffset + 26);
    final nameLength = source.readUint16();
    final extraLength = source.readUint16();
    source.skip(nameLength + extraLength);
    final encrypted = source.subset(
      position: source.position,
      length: header.compressedSize,
    );
    final salt = encrypted.readBytes(saltLength).toUint8List();
    final verification = encrypted.readBytes(2).toUint8List();
    final derived = _deriveAesKey(password, salt, keyLength);
    if (!_constantTimeEquals(verification, derived.sublist(keyLength * 2))) {
      throw Exception('password error');
    }
    final cipher = _WinZipAesCtr(derived.sublist(0, keyLength));
    final hmac = pc.HMac(pc.SHA1Digest(), 64)
      ..init(pc.KeyParameter(derived.sublist(keyLength, keyLength * 2)));
    final payloadLength = encrypted.length - 10;
    final compressedOutput = OutputFileStream(compressedPath);
    try {
      var remaining = payloadLength;
      while (remaining > 0) {
        final count = remaining > 64 * 1024 ? 64 * 1024 : remaining;
        final encryptedChunk = encrypted.readBytes(count).toUint8List();
        hmac.update(encryptedChunk, 0, encryptedChunk.length);
        cipher.decrypt(encryptedChunk);
        compressedOutput.writeBytes(encryptedChunk);
        remaining -= count;
      }
    } finally {
      compressedOutput.closeSync();
    }
    final expectedMac = encrypted.readBytes(10).toUint8List();
    final mac = Uint8List(hmac.macSize);
    hmac.doFinal(mac, 0);
    if (!_constantTimeEquals(expectedMac, mac.sublist(0, 10))) {
      throw Exception('macs don\'t match');
    }
    final compressedInput = InputFileStream(compressedPath);
    final output = OutputFileStream(outputPath);
    try {
      _decodeZipCompressedData(
        compressedInput,
        output,
        details.compressionMethod,
      );
    } finally {
      output.closeSync();
      compressedInput.closeSync();
    }
  } finally {
    source.closeSync();
    _deleteWorkerPartialFile(compressedPath);
  }
}

Uint8List _deriveAesKey(String password, Uint8List salt, int keyLength) {
  final derivator = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA1Digest(), 64))
    ..init(pc.Pbkdf2Parameters(salt, 1000, keyLength * 2 + 2));
  return derivator.process(Uint8List.fromList(password.codeUnits));
}

bool _constantTimeEquals(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var value = 0;
  for (var index = 0; index < left.length; index++) {
    value |= left[index] ^ right[index];
  }
  return value == 0;
}

class _WinZipAesCtr {
  _WinZipAesCtr(List<int> key)
    : _engine =
          pc.AESEngine()..init(true, pc.KeyParameter(Uint8List.fromList(key)));

  final pc.AESEngine _engine;
  final _counter = Uint8List(16);
  final _block = Uint8List(16);
  var _nonce = 1;

  void decrypt(Uint8List bytes) {
    for (var offset = 0; offset < bytes.length; offset += 16) {
      _counter.fillRange(0, _counter.length, 0);
      _counter[0] = _nonce & 0xff;
      _counter[1] = (_nonce >> 8) & 0xff;
      _counter[2] = (_nonce >> 16) & 0xff;
      _counter[3] = (_nonce >> 24) & 0xff;
      _engine.processBlock(_counter, 0, _block, 0);
      final size = bytes.length - offset < 16 ? bytes.length - offset : 16;
      for (var index = 0; index < size; index++) {
        bytes[offset + index] ^= _block[index];
      }
      _nonce++;
    }
  }
}

void _extractZipCryptoEntryStreaming({
  required String zipPath,
  required ZipFileHeader header,
  required String password,
  required String outputPath,
}) {
  final source = InputFileStream(zipPath);
  try {
    source.setPosition(header.localHeaderOffset + 26);
    final nameLength = source.readUint16();
    final extraLength = source.readUint16();
    source.skip(nameLength + extraLength);
    final encrypted = source.subset(
      position: source.position,
      length: header.compressedSize,
    );
    final decryptor = _ZipCryptoStreamDecryptor(password);
    final cryptoHeader = decryptor.decrypt(
      encrypted.readBytes(12).toUint8List(),
    );
    final expected =
        header.generalPurposeBitFlag & 0x08 != 0
            ? (header.lastModifiedFileTime >> 8) & 0xff
            : (header.crc32 >> 24) & 0xff;
    if (cryptoHeader.last != expected) throw Exception('password error');
    final compressedPath = '$outputPath.compressed';
    final compressedOutput = OutputFileStream(compressedPath);
    try {
      while (!encrypted.isEOS) {
        final count =
            encrypted.length > 64 * 1024 ? 64 * 1024 : encrypted.length;
        compressedOutput.writeBytes(
          decryptor.decrypt(encrypted.readBytes(count).toUint8List()),
        );
      }
    } finally {
      compressedOutput.closeSync();
    }
    final compressedInput = InputFileStream(compressedPath);
    final output = OutputFileStream(outputPath);
    try {
      _decodeZipCompressedData(
        compressedInput,
        output,
        header.compressionMethod,
      );
    } finally {
      output.closeSync();
      compressedInput.closeSync();
      _deleteWorkerPartialFile(compressedPath);
    }
  } finally {
    source.closeSync();
  }
}

class _ZipCryptoStreamDecryptor {
  _ZipCryptoStreamDecryptor(String password) {
    for (final codeUnit in password.codeUnits) {
      _update(codeUnit);
    }
  }

  int _key0 = 305419896;
  int _key1 = 591751049;
  int _key2 = 878082192;

  Uint8List decrypt(Uint8List bytes) {
    for (var index = 0; index < bytes.length; index++) {
      final plain = bytes[index] ^ _decryptByte();
      _update(plain);
      bytes[index] = plain;
    }
    return bytes;
  }

  int _decryptByte() {
    final value = (_key2 & 0xffff) | 2;
    return ((value * (value ^ 1)) >> 8) & 0xff;
  }

  void _update(int value) {
    _key0 = getCrc32Byte(_key0, value);
    _key1 = ((_key1 + (_key0 & 0xff)) * 134775813 + 1) & 0xffffffff;
    _key2 = getCrc32Byte(_key2, (_key1 >> 24) & 0xff);
  }
}

void _deleteWorkerPartialFile(String path) {
  try {
    final partial = File(path);
    if (partial.existsSync()) partial.deleteSync();
  } catch (_) {}
}
