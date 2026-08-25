import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/error/omao_exception.dart';
import '../../../../core/storage/file_manager.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../application/providers/import_providers.dart';
import '../../application/providers/player_providers.dart';
import '../../application/providers/resonance_providers.dart';
import '../../application/providers/subtitle_providers.dart';
import '../../application/services/import_service.dart';
import '../../application/services/media_support.dart';
import '../../application/services/subtitle_service.dart';
import '../../domain/models/audio_entry.dart';
import '../../domain/models/subtitle.dart';
import '../../domain/repositories/resonance_repository.dart';
import 'import_instruction_sheet.dart';

class SubtitleCoverImportSheet extends ConsumerStatefulWidget {
  const SubtitleCoverImportSheet({
    super.key,
    required this.entry,
    this.allowCoverImport = false,
  });

  final AudioEntry entry;
  final bool allowCoverImport;

  static const _title = '导入资源';

  static Future<void> show(
    BuildContext context, {
    required AudioEntry entry,
    bool allowCoverImport = false,
  }) {
    final tokens = AppearanceTokenCatalog.player(
      ProviderScope.containerOf(context).read(appAppearanceProvider),
    );
    return showModalBottomSheet(
      context: context,
      backgroundColor: tokens.sheetBackground,//当前弹框页面的背景
      builder:
          (_) => SubtitleCoverImportSheet(
            entry: entry,
            allowCoverImport: allowCoverImport,
          ),
    );
  }

  /// Directly opens file picker for subtitle import without showing the
  /// bottom sheet. Used by the no-subtitle placeholder's import button.
  static Future<void> pickAndImportSubtitle({
    required BuildContext context,
    required WidgetRef ref,
    required int entryId,
  }) async {
    final importService = await ref.read(importServiceProvider.future);
    final allowedExtensions = importService.subtitleExtensions.toList();

    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.any,
      withData: true,
      withReadStream: true,
    );
    if (result == null || result.files.isEmpty) return;

    final pickedFile = result.files.first;
    final ext =
        pickedFile.extension?.toLowerCase() ??
        pickedFile.name.split('.').last.toLowerCase();
    if (!allowedExtensions.contains(ext)) {
      if (context.mounted) {
        TopBannerToast.show(context, message: '不支持的文件格式: .$ext');
      }
      return;
    }

    try {
      final fileManager = ref.read(fileManagerProvider);
      final importDir = fileManager.getImportDirectory();
      final destPath = await _copyFileToImportDir(importDir, pickedFile);
      final repo = ref.read(resonanceRepositoryProvider);
      final subtitleService = ref.read(subtitleServiceProvider);

      // Validate
      final content = await subtitleService.readTextFile(destPath);
      if (content.trim().isEmpty) {
        throw Exception('字幕文件为空');
      }

      // Delete existing subtitles
      final existing = await repo.getSubtitlesForEntry(entryId);
      for (final sub in existing) {
        final f = File(sub.filePath);
        if (await f.exists()) await f.delete();
      }
      await repo.deleteSubtitlesForEntry(entryId);

      // Insert new subtitle
      final subtitleExt =
          p.extension(destPath).toLowerCase().replaceFirst('.', '');
      final format =
          SubtitleFormat.values.where((f) => f.name == subtitleExt).firstOrNull ??
          SubtitleFormat.srt;
      await repo.insertSubtitle(
        SubtitleRef(
          id: 0,
          entryId: entryId,
          language: 'default',
          filePath: destPath,
          format: format,
        ),
      );

      // Refresh subtitle in player
      ref.invalidate(currentSubtitleNotifierProvider);

      if (context.mounted) {
        TopBannerToast.show(
          context,
          message: '字幕导入成功',
          isError: false,
        );
      }
    } catch (e) {
      if (context.mounted) {
        TopBannerToast.show(
          context,
          message: e.errorDisplayMessage,
        );
      }
    }
  }

  static Future<String> _copyFileToImportDir(
    String importDir,
    PlatformFile file,
  ) async {
    final destPath = p.join(importDir, file.name);
    final destFile = File(destPath);
    await destFile.parent.create(recursive: true);
    if (file.path != null) {
      await File(file.path!).copy(destPath);
    } else if (file.bytes != null) {
      await destFile.writeAsBytes(file.bytes!);
    }
    return destPath;
  }

  @override
  ConsumerState<SubtitleCoverImportSheet> createState() =>
      _SubtitleCoverImportSheetState();
}

class _SubtitleCoverImportSheetState
    extends ConsumerState<SubtitleCoverImportSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(
        SubtitleCoverImportSheet._title,
        TextDirection.ltr,
      );
    });
  }

  AudioEntry get entry => widget.entry;

  @override
  Widget build(BuildContext context) {
    final tokens = AppearanceTokenCatalog.player(
      ref.watch(appAppearanceProvider),
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Semantics(
                    header: true,
                    label: SubtitleCoverImportSheet._title,
                    child: const ExcludeSemantics(
                      child: Text(
                        SubtitleCoverImportSheet._title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF79747E),
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: '帮助',
                    identifier: 'resonance.import.resource.help',
                    child: ExcludeSemantics(
                      child: GestureDetector(
                        onTap: () => ImportInstructionSheet.show(context),
                        child: AppIcons.icon(
                          AppIcons.help,
                          size: 22,
                          color: const Color(0xFF79747E),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 0),
                child: Divider(height: 1, thickness: 0.5, color: Color(0x44FFFFFF)),
            ),
            const SizedBox(height: 8),
            _ImportOption(
              svgPath: AppIcons.subtitle,
              label: '字幕',
              semanticsIdentifier: 'resonance.import.resource.subtitle',
              tokens: tokens,
              onTap: () => _onTap(context, _ManualImportType.subtitle),
            ),
            _ImportOption(
              svgPath: AppIcons.translate,
              label: '台本',
              semanticsIdentifier: 'resonance.import.resource.script',
              tokens: tokens,
              onTap: () => _onTap(context, _ManualImportType.script),
            ),
            if (widget.allowCoverImport)
              _ImportOption(
                svgPath: AppIcons.changeCover,
                label: '封面',
                semanticsIdentifier: 'resonance.import.resource.cover',
                tokens: tokens,
                onTap: () => _onTap(context, _ManualImportType.cover),
              ),
          ],
        ),
      ),
    );
  }

  void _onTap(BuildContext context, _ManualImportType type) {
    // 在 pop 之前把所有需要的 provider 值读出来，避免 dispose 后使用 ref
    final feedbackOverlay = Navigator.of(context, rootNavigator: true).overlay;
    final feedbackTopPadding = MediaQuery.paddingOf(context).top;
    final importServiceFuture = ref.read(importServiceProvider.future);
    final fileManager = ref.read(fileManagerProvider);
    final repo = ref.read(resonanceRepositoryProvider);
    final playerNotifier = ref.read(playerStateNotifierProvider.notifier);
    final subtitleService = ref.read(subtitleServiceProvider);
    final resourceRefreshTick = ref.read(
      entryResourceRefreshTickProvider(entry.id).notifier,
    );
    final playerState = ref.read(playerStateNotifierProvider);
    final resumePlaybackAfterPicker =
        playerState.currentEntry != null && playerState.isPlaying;

    Navigator.of(context).pop();

    _pickAndImport(
      type: type,
      feedbackOverlay: feedbackOverlay,
      feedbackTopPadding: feedbackTopPadding,
      importServiceFuture: importServiceFuture,
      fileManager: fileManager,
      repo: repo,
      playerNotifier: playerNotifier,
      subtitleService: subtitleService,
      resourceRefreshTick: resourceRefreshTick,
      resumePlaybackAfterPicker: resumePlaybackAfterPicker,
    );
  }

  Future<void> _pickAndImport({
    required _ManualImportType type,
    required OverlayState? feedbackOverlay,
    required double feedbackTopPadding,
    required Future<ImportService> importServiceFuture,
    required FileManager fileManager,
    required ResonanceRepository repo,
    required PlayerStateNotifier playerNotifier,
    required SubtitleService subtitleService,
    required StateController<int> resourceRefreshTick,
    required bool resumePlaybackAfterPicker,
  }) async {
    final importService = await importServiceFuture;
    final allowedExtensions = switch (type) {
      _ManualImportType.subtitle => importService.subtitleExtensions.toList(),
      _ManualImportType.script => importService.scriptExtensions.toList(),
      _ManualImportType.cover => importService.coverExtensions.toList(),
    };

    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.any,
      withData: true,
      withReadStream: true,
    );
    if (result == null || result.files.isEmpty) {
      await _resumePlaybackIfNeeded(
        playerNotifier,
        shouldResume: resumePlaybackAfterPicker,
      );
      return;
    }

    try {
      final importDir = fileManager.getImportDirectory();
      final pickedFile = result.files.first;
      final ext =
          pickedFile.extension?.toLowerCase() ??
          pickedFile.name.split('.').last.toLowerCase();
      if (!allowedExtensions.contains(ext)) {
        if (feedbackOverlay != null) {
          TopBannerToast.showOnOverlay(
            feedbackOverlay,
            topPadding: feedbackTopPadding,
            message: '不支持的文件格式: .$ext',
          );
        }
        await _resumePlaybackIfNeeded(
          playerNotifier,
          shouldResume: resumePlaybackAfterPicker,
        );
        return;
      }
      final destPath = await _copyIntoImportDirectory(importDir, pickedFile);

      switch (type) {
        case _ManualImportType.subtitle:
          await _replaceSubtitles(repo, destPath, subtitleService);
          resourceRefreshTick.state++;
          break;
        case _ManualImportType.script:
          await _replaceScript(repo, destPath);
          resourceRefreshTick.state++;
          break;
        case _ManualImportType.cover:
          await _replaceCover(repo, playerNotifier, destPath);
          break;
      }

      _showMessage(
        feedbackOverlay,
        feedbackTopPadding,
        '${type.label}导入成功',
        isError: false,
      );
    } catch (e) {
      _showMessage(feedbackOverlay, feedbackTopPadding, '导入失败: $e');
    } finally {
      await _resumePlaybackIfNeeded(
        playerNotifier,
        shouldResume: resumePlaybackAfterPicker,
      );
    }
  }

  Future<void> _replaceSubtitles(
    ResonanceRepository repo,
    String destPath,
    SubtitleService subtitleService,
  ) async {
    await _validateSubtitleFile(destPath, subtitleService);

    final existingSubs = await repo.getSubtitlesForEntry(entry.id);
    for (final sub in existingSubs) {
      await _deleteFileIfExists(sub.filePath);
    }
    await repo.deleteSubtitlesForEntry(entry.id);

    final ext = p.extension(destPath).toLowerCase().replaceFirst('.', '');
    final format =
        SubtitleFormat.values.where((f) => f.name == ext).firstOrNull ??
        SubtitleFormat.srt;

    await repo.insertSubtitle(
      SubtitleRef(
        id: 0,
        entryId: entry.id,
        language: 'default',
        filePath: destPath,
        format: format,
      ),
    );
  }

  Future<void> _validateSubtitleFile(
    String path,
    SubtitleService subtitleService,
  ) async {
    final content = await subtitleService.readTextFile(path);
    if (content.trim().isEmpty) {
      throw Exception('字幕文件为空');
    }

    final ext = p.extension(path).toLowerCase().replaceFirst('.', '');
    final format =
        SubtitleFormat.values.where((f) => f.name == ext).firstOrNull;
    if (format == null) {
      throw Exception('不支持的字幕格式: .$ext');
    }

    try {
      final parsed = subtitleService.parse(
        SubtitleRef(
          id: 0,
          entryId: entry.id,
          language: 'default',
          filePath: path,
          format: format,
        ),
        content,
      );
      if (parsed.cues.isEmpty) {
        throw Exception('字幕内容为空或格式不受支持');
      }
    } on Exception {
      rethrow;
    } catch (_) {
      throw Exception('字幕解析失败，请检查字幕格式或编码');
    }
  }

  Future<void> _replaceScript(ResonanceRepository repo, String destPath) async {
    final existingScriptPath = await repo.getScriptFilePathForEntry(entry.id);
    if (existingScriptPath != null) {
      await _deleteFileIfExists(existingScriptPath);
    }
    await repo.deleteScriptFilesForEntry(entry.id);
    await repo.insertScriptFile(entry.id, destPath);
  }

  Future<void> _replaceCover(
    ResonanceRepository repo,
    PlayerStateNotifier playerNotifier,
    String destPath,
  ) async {
    if (entry.coverPath != null) {
      await _deleteFileIfExists(entry.coverPath!);
    }

    final updatedEntry = entry.copyWith(coverPath: destPath);
    await repo.updateEntry(updatedEntry);
    await playerNotifier.refreshCurrentEntry(updatedEntry);
  }

  Future<String> _copyIntoImportDirectory(
    String importDir,
    PlatformFile file,
  ) async {
    final fileName = file.name.trim();
    if (fileName.isEmpty) {
      throw Exception('所选文件缺少文件名');
    }

    var destPath = p.join(importDir, fileName);
    var counter = 1;
    while (await File(destPath).exists()) {
      final baseName = p.basenameWithoutExtension(fileName);
      final ext = p.extension(fileName);
      destPath = p.join(importDir, '$baseName($counter)$ext');
      counter++;
    }

    await ResonanceMediaSupport.runWithPendingFsRetry(() async {
      final destFile = File(destPath);
      if (await destFile.exists()) {
        await destFile.delete();
      }

      final readStream = file.readStream;
      if (readStream != null) {
        final sink = destFile.openWrite();
        try {
          await sink.addStream(readStream);
        } finally {
          await sink.close();
        }
        return;
      }

      final bytes = file.bytes;
      if (bytes != null) {
        await destFile.writeAsBytes(bytes, flush: true);
        return;
      }

      final sourcePath = file.path?.trim();
      if (sourcePath == null || sourcePath.isEmpty) {
        throw Exception('系统未返回可读取的文件内容，请换用“文件”来源后重试');
      }

      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) {
        throw Exception('所选文件无法读取: ${file.name}');
      }

      final sink = destFile.openWrite();
      try {
        await sink.addStream(sourceFile.openRead());
      } finally {
        await sink.close();
      }
    });

    return destPath;
  }

  Future<void> _deleteFileIfExists(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> _resumePlaybackIfNeeded(
    PlayerStateNotifier playerNotifier, {
    required bool shouldResume,
  }) async {
    if (!shouldResume) return;
    try {
      await playerNotifier.play();
    } catch (_) {}
  }

  void _showMessage(
    OverlayState? overlay,
    double topPadding,
    String text, {
    bool isError = true,
  }) {
    if (overlay == null || !overlay.mounted) return;
    TopBannerToast.showOnOverlay(
      overlay,
      message: text,
      isError: isError,
      topPadding: topPadding,
    );
  }
}

enum _ManualImportType {
  subtitle('字幕'),
  script('台本'),
  cover('封面');

  const _ManualImportType(this.label);

  final String label;
}

class _ImportOption extends StatelessWidget {
  const _ImportOption({
    required this.svgPath,
    required this.label,
    required this.semanticsIdentifier,
    required this.tokens,
    required this.onTap,
  });

  final String svgPath;
  final String label;
  final String semanticsIdentifier;
  final PlayerAppearanceTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Material(
            color: tokens.sheetOptionCardBackground,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    AppIcons.icon(
                      svgPath,
                      size: 24,
                      color: tokens.sheetActionIconColor,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 16,
                        color: tokens.sheetPrimaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
