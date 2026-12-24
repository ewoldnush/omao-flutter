import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/storage/file_manager.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../models/import_cover_match.dart';
import '../models/import_preview.dart';
import '../../domain/models/audio_entry.dart';
import '../../domain/models/import_result.dart';
import '../../domain/models/subtitle.dart';
import '../../domain/repositories/resonance_repository.dart';
import '../services/import_service.dart';
import '../services/import_preparation_artifacts.dart';
import '../services/import_batch_cleanup_runtime.dart';
import '../services/resource_import_file_storage.dart';
import '../services/zip_password_verifier.dart';
import 'audio_analysis_providers.dart';
import 'player_providers.dart';
import 'resonance_providers.dart';

part 'import_providers.g.dart';

final recentlyImportedEntryIdsProvider = StateProvider<List<int>>(
  (ref) => const [],
);

@riverpod
Future<ImportService> importService(Ref ref) async {
  final fileManager = ref.read(fileManagerProvider);
  final importDir = fileManager.getImportDirectory();
  return ImportService(importDirectory: importDir);
}

enum ImportStatus {
  idle,
  picking,
  preview,
  importing,
  cancelling,
  coverMatching,
  coverMatchMedia,
  done,
  error,
}

class ImportState {
  const ImportState({
    required this.status,
    this.preview,
    this.result,
    this.error,
    this.current = 0,
    this.total = 0,
    this.zipPassword,
    this.zipPasswordCheckStatus = ZipPasswordCheckStatus.notRequired,
    this.coverStagingDir,
    this.coverImages = const [],
    this.importedEntries = const [],
    this.coverMatchDraft = const {},
    this.activeCoverMatchId,
    this.showCoverMatchEntryOnResult = false,
  });

  final ImportStatus status;
  final ImportPreview? preview;
  final ImportResult? result;
  final String? error;
  final int current;
  final int total;
  final String? zipPassword;
  final ZipPasswordCheckStatus zipPasswordCheckStatus;

  /// 封面手动匹配暂存目录（`omao_cover_staging_*`），会话结束后删除。
  final String? coverStagingDir;
  final List<ImportCoverImageItem> coverImages;
  final List<ImportCoverMatchEntry> importedEntries;

  /// 封面 id -> 已选音频 entryId（内存草稿，确认匹配后持久化）。
  final Map<String, Set<int>> coverMatchDraft;
  final String? activeCoverMatchId;

  /// 从封面匹配页（跳过/完成）进入结果页时为 true，用于展示封面匹配入口卡片。
  final bool showCoverMatchEntryOnResult;

  ImportState copyWith({
    ImportStatus? status,
    ImportPreview? preview,
    bool clearPreview = false,
    ImportResult? result,
    bool clearResult = false,
    String? error,
    bool clearError = false,
    int? current,
    int? total,
    String? zipPassword,
    bool clearZipPassword = false,
    ZipPasswordCheckStatus? zipPasswordCheckStatus,
    String? coverStagingDir,
    bool clearCoverStagingDir = false,
    List<ImportCoverImageItem>? coverImages,
    bool clearCoverImages = false,
    List<ImportCoverMatchEntry>? importedEntries,
    bool clearImportedEntries = false,
    Map<String, Set<int>>? coverMatchDraft,
    String? activeCoverMatchId,
    bool clearActiveCoverMatchId = false,
    bool? showCoverMatchEntryOnResult,
  }) {
    return ImportState(
      status: status ?? this.status,
      preview: clearPreview ? null : (preview ?? this.preview),
      result: clearResult ? null : (result ?? this.result),
      error: clearError ? null : (error ?? this.error),
      current: current ?? this.current,
      total: total ?? this.total,
      zipPassword: clearZipPassword ? null : (zipPassword ?? this.zipPassword),
      zipPasswordCheckStatus:
          zipPasswordCheckStatus ?? this.zipPasswordCheckStatus,
      coverStagingDir:
          clearCoverStagingDir
              ? null
              : (coverStagingDir ?? this.coverStagingDir),
      coverImages:
          clearCoverImages ? const [] : (coverImages ?? this.coverImages),
      importedEntries:
          clearImportedEntries
              ? const []
              : (importedEntries ?? this.importedEntries),
      coverMatchDraft: coverMatchDraft ?? this.coverMatchDraft,
      activeCoverMatchId:
          clearActiveCoverMatchId
              ? null
              : (activeCoverMatchId ?? this.activeCoverMatchId),
      showCoverMatchEntryOnResult:
          showCoverMatchEntryOnResult ?? this.showCoverMatchEntryOnResult,
    );
  }

  /// 该音频是否已被其它封面占用（当前草稿内）。
  bool isEntryClaimedByOtherCover(int entryId, String currentCoverId) {
    for (final entry in coverMatchDraft.entries) {
      if (entry.key == currentCoverId) continue;
      if (entry.value.contains(entryId)) return true;
    }
    return false;
  }

  Set<int> selectedEntryIdsForCover(String coverId) {
    return coverMatchDraft[coverId] ?? const {};
  }

  bool isCoverMatched(String coverId) {
    return (coverMatchDraft[coverId]?.isNotEmpty ?? false);
  }
}

ImportState _importState({
  required ImportStatus status,
  ImportPreview? preview,
  ImportResult? result,
  String? error,
  int current = 0,
  int total = 0,
  String? zipPassword,
  ZipPasswordCheckStatus zipPasswordCheckStatus =
      ZipPasswordCheckStatus.notRequired,
  String? coverStagingDir,
  List<ImportCoverImageItem> coverImages = const [],
  List<ImportCoverMatchEntry> importedEntries = const [],
  Map<String, Set<int>> coverMatchDraft = const {},
  String? activeCoverMatchId,
  bool showCoverMatchEntryOnResult = false,
}) => ImportState(
  status: status,
  preview: preview,
  result: result,
  error: error,
  current: current,
  total: total,
  zipPassword: zipPassword,
  zipPasswordCheckStatus: zipPasswordCheckStatus,
  coverStagingDir: coverStagingDir,
  coverImages: coverImages,
  importedEntries: importedEntries,
  coverMatchDraft: coverMatchDraft,
  activeCoverMatchId: activeCoverMatchId,
  showCoverMatchEntryOnResult: showCoverMatchEntryOnResult,
);

@riverpod
class ImportProgressNotifier extends _$ImportProgressNotifier {
  /// 最近一次取到的导入服务。
  ///
  /// 销毁阶段拿不到新的（见 [_cleanupImportTempArtifacts]），只能靠它兜底。
  ImportService? _cachedImportService;
  ImportCancellationToken? _activeImportCancellation;
  ImportBatchCleanupRuntime? _activeBatchCleanup;

  bool _disposed = false;

  @override
  ImportState build() {
    ref.onDispose(() {
      // 先把状态抄下来：回调返回后 state 就不能再读了。
      final preview = state.preview;
      final coverStagingDir = state.coverStagingDir;
      _disposed = true;
      // 页面离开不应让解压 worker 或后续持久化继续在后台运行。
      // importPreview 会在 worker 退出后自行清理它已创建但尚未来得及
      // 写入 state 的 ZIP 临时目录。
      _activeBatchCleanup?.beginBatchCleanup();
      _activeImportCancellation?.cancel();
      _cachedImportService?.cancelActiveZipExtraction();

      unawaited(
        _cleanupImportTempArtifacts(
          preview: preview,
          coverStagingDir: coverStagingDir,
        ),
      );
    });
    return _importState(status: ImportStatus.idle);
  }

  /// 取导入服务并缓存实例。
  Future<ImportService> _importService() async {
    final service = await ref.read(importServiceProvider.future);
    _cachedImportService = service;
    return service;
  }

  Future<void> pickFilesForPreview() async {
    final previousPreview = state.preview;
    state = _importState(status: ImportStatus.picking);

    try {
      final importSvc = await _importService();
      await _cleanupPreview(previousPreview);
      final paths = await importSvc.pickFiles();

      if (paths == null || paths.isEmpty) {
        state = _importState(status: ImportStatus.idle);
        return;
      }

      final preview = await importSvc.prepareFilesPreview(paths);
      state = _importState(status: ImportStatus.preview, preview: preview);
    } catch (e) {
      state = _importState(status: ImportStatus.error, error: '$e');
    }
  }

  Future<void> pickZipForPreview({String? zipPassword}) async {
    final previousPreview = state.preview;
    state = _importState(
      status: ImportStatus.picking,
      zipPassword: zipPassword,
    );

    try {
      final importSvc = await _importService();
      await _cleanupPreview(previousPreview);
      final zipPath = await importSvc.pickZipFile();

      if (zipPath == null) {
        state = _importState(status: ImportStatus.idle);
        return;
      }

      final preview = await importSvc.prepareZipPreview(zipPath);
      state = _importState(
        status: ImportStatus.preview,
        preview: preview,
        zipPassword: zipPassword,
        zipPasswordCheckStatus:
            preview.requiresZipPassword
                ? ZipPasswordCheckStatus.unchecked
                : ZipPasswordCheckStatus.notRequired,
      );
    } catch (e) {
      state = _importState(status: ImportStatus.error, error: '$e');
    }
  }

  void setZipPassword(String password) {
    final normalized = password.trim();
    state = state.copyWith(
      zipPassword: normalized.isEmpty ? null : normalized,
      clearZipPassword: normalized.isEmpty,
      clearError: true,
      zipPasswordCheckStatus:
          state.preview?.requiresZipPassword == true
              ? ZipPasswordCheckStatus.unchecked
              : ZipPasswordCheckStatus.notRequired,
    );
  }

  Future<void> precheckZipPassword() async {
    final preview = state.preview;
    final password = state.zipPassword;
    if (preview == null || password == null || password.isEmpty) return;
    state = state.copyWith(
      zipPasswordCheckStatus: ZipPasswordCheckStatus.checking,
    );
    try {
      final result = await (await _importService()).precheckZipPassword(
        preview: preview,
        password: password,
      );
      if (state.preview != preview || state.zipPassword != password) return;
      state = state.copyWith(zipPasswordCheckStatus: result.status);
    } catch (error) {
      // A picker cache can disappear outside the app's control. Never leave
      // the password UI in checking state: keep the preview actionable and
      // tell the user to choose the archive again.
      if (state.preview != preview || state.zipPassword != password) return;
      state = state.copyWith(
        zipPasswordCheckStatus: ZipPasswordCheckStatus.unchecked,
        error: '压缩包已不可用，请重新选择',
      );
    }
  }

  void togglePreviewSelection(String path) {
    final preview = state.preview;
    if (preview == null) return;

    final updatedItems = preview.items
        .map((item) {
          if (item.path != path || !item.selectable) {
            return item;
          }
          return item.copyWith(selected: !item.selected);
        })
        .toList(growable: false);

    state = state.copyWith(
      status: ImportStatus.preview,
      preview: preview.copyWith(items: updatedItems),
    );
  }

  void selectAll() {
    final preview = state.preview;
    if (preview == null) return;

    final updatedItems = preview.items
        .map((item) => item.selectable ? item.copyWith(selected: true) : item)
        .toList(growable: false);

    state = state.copyWith(
      status: ImportStatus.preview,
      preview: preview.copyWith(items: updatedItems),
    );
  }

  void invertSelection() {
    final preview = state.preview;
    if (preview == null) return;

    final updatedItems = preview.items
        .map(
          (item) =>
              item.selectable ? item.copyWith(selected: !item.selected) : item,
        )
        .toList(growable: false);

    state = state.copyWith(
      status: ImportStatus.preview,
      preview: preview.copyWith(items: updatedItems),
    );
  }

  Future<void> importSelected() async {
    final preview = state.preview;
    if (preview == null) {
      state = _importState(status: ImportStatus.error, error: '没有可导入的预览内容');
      return;
    }

    if (preview.requiresZipPassword &&
        (state.zipPassword == null || state.zipPassword!.isEmpty)) {
      state = state.copyWith(status: ImportStatus.preview, error: '请输入压缩包密码');
      return;
    }

    if (preview.requiresZipPassword) {
      await precheckZipPassword();
      if (state.preview != preview) return;
      if (state.zipPasswordCheckStatus == ZipPasswordCheckStatus.rejected) {
        state = state.copyWith(
          status: ImportStatus.preview,
          error: '密码错误，请重新输入',
        );
        return;
      }
      if (state.zipPasswordCheckStatus != ZipPasswordCheckStatus.accepted &&
          state.zipPasswordCheckStatus != ZipPasswordCheckStatus.unsupported) {
        return;
      }
    }

    final cancellation = ImportCancellationToken();
    _activeImportCancellation = cancellation;
    final importPassword = state.zipPassword;
    final passwordCheckStatus = state.zipPasswordCheckStatus;
    final capturedStorage =
        ref.exists(userStorageNotifierProvider)
            ? ref.read(userStorageNotifierProvider).valueOrNull
            : null;
    ImportExecutionOutcome? outcome;
    ImportBatchCleanupRuntime? runtime;
    String? coverStagingDir;
    List<ImportCoverMatchEntry> importedEntries = const [];

    try {
      final repo = ref.read(resonanceRepositoryProvider);
      final capturedDatabase = capturedStorage?.db;
      state = state.copyWith(
        status: ImportStatus.importing,
        current: 0,
        total: preview.selectedMediaCount,
        clearError: true,
      );
      final importSvc = await _importService();
      if (capturedStorage == null ||
          !identical(capturedStorage.db, capturedDatabase) ||
          p.normalize(p.absolute(importSvc.importDirectory)) !=
              p.normalize(p.absolute(capturedStorage.importDirectory))) {
        throw StateError('导入存储上下文不可用，无法安全完成导入');
      }
      final existingTitles = await repo.getAllEntryTitles();
      if (!identical(capturedStorage.db, capturedDatabase)) {
        throw StateError('导入存储上下文已失效');
      }

      outcome = await importSvc.importPreview(
        preview,
        existingTitles: existingTitles,
        password: state.zipPassword,
        cancellationToken: cancellation,
        onProgress: (current, total) {
          if (cancellation.isCancelled || _disposed) return;
          state = state.copyWith(
            status: ImportStatus.importing,
            current: current,
            total: total,
          );
        },
      );

      final execution = outcome;
      final artifacts = execution.preparationArtifacts;
      if (artifacts == null) {
        throw StateError('导入存储上下文不可用，无法安全完成导入');
      }
      runtime = ImportBatchCleanupRuntime(
        storage: capturedStorage,
        artifacts: artifacts,
        cancellation: cancellation,
        items: execution.result.succeeded,
      );
      _activeBatchCleanup = runtime;
      if (cancellation.isCancelled) runtime.beginBatchCleanup();
      cancellation.throwIfCancelled();
      importedEntries = await _persistImportedItems(
        execution.result,
        cancellation: cancellation,
        preparationArtifacts: artifacts,
        runtime: runtime,
        repository: repo,
      );
      cancellation.throwIfCancelled();
      if (importedEntries.isNotEmpty) {
        runtime.startBackgroundSignals(
          repository: repo,
          analysis: ref.read(audioAnalysisServiceProvider),
        );
      }

      final shouldManualCoverMatch = execution.coverMatchImagePaths.isNotEmpty;

      List<ImportCoverImageItem> coverImages = const [];
      if (shouldManualCoverMatch) {
        final staged = await importSvc.stageCoverMatchImages(
          execution.coverMatchImagePaths,
        );
        coverStagingDir = staged.directory.isEmpty ? null : staged.directory;
        cancellation.throwIfCancelled();
        coverImages = staged.paths
            .map((path) => ImportCoverImageItem(id: path, path: path))
            .toList(growable: false);
      }

      await importSvc.cleanupImportArtifacts(
        preview: preview,
        extractedDir: execution.zipExtractedDir,
      );
      cancellation.throwIfCancelled();

      if (shouldManualCoverMatch) {
        state = _importState(
          status: ImportStatus.coverMatching,
          preview: preview,
          result: execution.result,
          zipPassword: state.zipPassword,
          coverStagingDir: coverStagingDir,
          coverImages: coverImages,
          importedEntries: importedEntries,
        );
        return;
      }

      state = _importState(status: ImportStatus.done, result: execution.result);
    } catch (e) {
      if (runtime != null) {
        if (e is ImportCancelledException || cancellation.isCancelled) {
          runtime.beginBatchCleanup();
        } else {
          runtime.closeUnstarted();
        }
      }
      final importSvc =
          _disposed ? _cachedImportService : await _importService();
      if (importSvc != null) {
        await importSvc.cleanupImportArtifacts(
          extractedDir: outcome?.zipExtractedDir,
          coverStagingDir: coverStagingDir,
        );
      }
      if (e is ImportCancelledException || cancellation.isCancelled) {
        if (runtime != null) await runtime.rollbackAll();
        if (!_disposed) {
          state = _importState(
            status: ImportStatus.preview,
            preview: preview,
            zipPassword: importPassword,
            zipPasswordCheckStatus: passwordCheckStatus,
          );
        }
        return;
      }
      if (!_disposed) {
        state = state.copyWith(status: ImportStatus.error, error: '$e');
      }
    } finally {
      if (runtime != null) {
        runtime.finishForeground();
      } else {
        final prepared = outcome?.preparationArtifacts;
        if (prepared != null) unawaited(prepared.retainAll());
      }
      if (identical(_activeBatchCleanup, runtime)) _activeBatchCleanup = null;
      if (identical(_activeImportCancellation, cancellation)) {
        _activeImportCancellation = null;
      }
    }
  }

  Future<void> cancelImport() async {
    final cancellation = _activeImportCancellation;
    if (cancellation == null || cancellation.isCancelled) return;

    _activeBatchCleanup?.beginBatchCleanup();
    cancellation.cancel();
    state = state.copyWith(status: ImportStatus.cancelling, clearError: true);
    final importSvc = _cachedImportService;
    importSvc?.cancelActiveZipExtraction();
  }

  void openCoverMediaSelection(String coverId) {
    state = state.copyWith(
      status: ImportStatus.coverMatchMedia,
      activeCoverMatchId: coverId,
    );
  }

  void backFromCoverMediaSelection() {
    state = state.copyWith(
      status: ImportStatus.coverMatching,
      clearActiveCoverMatchId: true,
    );
  }

  void toggleCoverMediaSelection(int entryId) {
    final coverId = state.activeCoverMatchId;
    if (coverId == null) return;
    if (state.isEntryClaimedByOtherCover(entryId, coverId)) return;

    final current = {...state.selectedEntryIdsForCover(coverId)};
    if (current.contains(entryId)) {
      current.remove(entryId);
    } else {
      current.add(entryId);
    }

    final draft = Map<String, Set<int>>.from(state.coverMatchDraft);
    if (current.isEmpty) {
      draft.remove(coverId);
    } else {
      draft[coverId] = current;
    }

    state = state.copyWith(coverMatchDraft: draft);
  }

  void confirmCoverMediaSelection() {
    backFromCoverMediaSelection();
  }

  /// 跳过封面匹配：不做映射持久化，直接进入结果页。
  void skipCoverMatching() {
    if (state.result == null) return;
    state = state.copyWith(
      status: ImportStatus.done,
      clearActiveCoverMatchId: true,
      showCoverMatchEntryOnResult: true,
    );
  }

  /// 从结果页重新进入封面匹配页，保留上次草稿选择。
  void reopenCoverMatching() {
    if (!state.showCoverMatchEntryOnResult || state.coverImages.isEmpty) {
      return;
    }
    state = state.copyWith(
      status: ImportStatus.coverMatching,
      clearActiveCoverMatchId: true,
    );
  }

  /// 确认手动封面匹配并持久化，再进入结果页。
  Future<void> confirmCoverMatching() async {
    final draft = state.coverMatchDraft;
    if (draft.isNotEmpty) {
      final importSvc = await _importService();
      final repo = ref.read(resonanceRepositoryProvider);

      for (final image in state.coverImages) {
        final entryIds = draft[image.id];
        if (entryIds == null || entryIds.isEmpty) continue;

        final destCoverPath = await importSvc.copyCoverToImportDir(image.path);
        for (final entryId in entryIds) {
          final entry = await repo.getEntry(entryId);
          if (entry == null) continue;

          final oldCover = entry.coverPath;
          if (oldCover != null &&
              p.normalize(oldCover) != p.normalize(destCoverPath)) {
            await _deleteFileIfExists(oldCover);
          }

          final updatedEntry = entry.copyWith(coverPath: destCoverPath);
          await repo.updateEntry(updatedEntry);
          await ref
              .read(playerStateNotifierProvider.notifier)
              .refreshCurrentEntry(updatedEntry);
        }
      }

      ref.invalidate(audioEntriesProvider);
    }

    skipCoverMatching();
  }

  Future<void> pickAndImport({String? zipPassword}) async {
    await pickFilesForPreview();
    if (state.preview != null) {
      await importSelected();
    }
  }

  Future<void> pickZipAndImport({String? zipPassword}) async {
    await pickZipForPreview(zipPassword: zipPassword);
    if (state.preview != null) {
      await importSelected();
    }
  }

  Future<List<ImportCoverMatchEntry>> _persistImportedItems(
    ImportResult result, {
    required ImportCancellationToken cancellation,
    required ImportPreparationArtifacts preparationArtifacts,
    required ImportBatchCleanupRuntime runtime,
    required ResonanceRepository repository,
  }) async {
    final repo = repository;
    final importDirectory = runtime.artifacts.importsRoot;
    final resourceStorage = ResourceImportFileStorage();
    final importedEntryIds = <int>[];
    final coverEntries = <ImportCoverMatchEntry>[];
    Future<void> rollbackCancelledPersistence() async {
      await runtime.rollbackAll();
      if (!_disposed) {
        ref.read(recentlyImportedEntryIdsProvider.notifier).state = const [];
      }
    }

    for (var index = 0; index < result.succeeded.length; index++) {
      final item = result.succeeded[index];
      final preparationItemId = runtime.itemIds[index];
      if (cancellation.isCancelled) {
        await rollbackCancelledPersistence();
        cancellation.throwIfCancelled();
      }
      final entry = AudioEntry(
        id: 0,
        title: item.title,
        filePath: item.filePath,
        mediaType: item.mediaType,
        artist: item.artist,
        album: item.album,
        durationMs: item.durationMs,
      );
      int? entryId;
      try {
        preparationArtifacts.inventory.beginDatabaseWrite(preparationItemId);
        entryId = await repo.insertEntry(entry);
        preparationArtifacts.inventory.recordEntryBinding(
          preparationItemId,
          entryId: entryId,
          mediaPath: item.filePath,
        );
        runtime.context.onEntryBindingConfirmed(preparationItemId);
        cancellation.throwIfCancelled();
        final coverPath = await _moveInitialResource(
          sourcePath: item.coverPath,
          resourceType: 'cover',
          entryId: entryId,
          importDirectory: importDirectory,
          storage: resourceStorage,
          preparationArtifacts: preparationArtifacts,
          preparationItemId: preparationItemId,
        );
        cancellation.throwIfCancelled();
        if (coverPath != null) {
          await repo.updateEntry(
            entry.copyWith(id: entryId, coverPath: coverPath),
          );
          cancellation.throwIfCancelled();
        }

        final subtitlePath = await _moveInitialResource(
          sourcePath: item.subtitlePath,
          resourceType: 'subtitle',
          entryId: entryId,
          importDirectory: importDirectory,
          storage: resourceStorage,
          preparationArtifacts: preparationArtifacts,
          preparationItemId: preparationItemId,
        );
        cancellation.throwIfCancelled();
        if (subtitlePath != null) {
          final ext = subtitlePath.split('.').last.toLowerCase();
          final format =
              SubtitleFormat.values.where((f) => f.name == ext).firstOrNull ??
              SubtitleFormat.srt;
          await repo.insertSubtitle(
            SubtitleRef(
              id: 0,
              entryId: entryId,
              language: 'default',
              filePath: subtitlePath,
              format: format,
            ),
          );
          cancellation.throwIfCancelled();
        }

        final signalPath = await _moveInitialResource(
          sourcePath: item.signalPath,
          resourceType: 'signal',
          entryId: entryId,
          importDirectory: importDirectory,
          storage: resourceStorage,
          preparationArtifacts: preparationArtifacts,
          preparationItemId: preparationItemId,
        );
        cancellation.throwIfCancelled();
        if (signalPath != null) {
          await repo.insertSignalFile(entryId, signalPath);
          cancellation.throwIfCancelled();
        }

        final scriptPath = await _moveInitialResource(
          sourcePath: item.scriptPath,
          resourceType: 'script',
          entryId: entryId,
          importDirectory: importDirectory,
          storage: resourceStorage,
          preparationArtifacts: preparationArtifacts,
          preparationItemId: preparationItemId,
        );
        cancellation.throwIfCancelled();
        if (scriptPath != null) {
          await repo.insertScriptFile(entryId, scriptPath);
          cancellation.throwIfCancelled();
        }
        preparationArtifacts.inventory.confirmPersisted(preparationItemId);
      } catch (_) {
        if (cancellation.isCancelled) {
          await rollbackCancelledPersistence();
        } else {
          await runtime.failItemAndUnstarted(preparationItemId);
        }
        rethrow;
      }

      importedEntryIds.add(entryId);
      coverEntries.add(
        ImportCoverMatchEntry(
          entryId: entryId,
          title: item.title,
          artist: item.artist,
        ),
      );
    }

    if (cancellation.isCancelled) {
      await rollbackCancelledPersistence();
      cancellation.throwIfCancelled();
    }

    if (!_disposed) {
      ref.read(recentlyImportedEntryIdsProvider.notifier).state =
          importedEntryIds;
    }

    return coverEntries;
  }

  Future<String?> _moveInitialResource({
    required String? sourcePath,
    required String resourceType,
    required int entryId,
    required String importDirectory,
    required ResourceImportFileStorage storage,
    ImportPreparationArtifacts? preparationArtifacts,
    String? preparationItemId,
  }) async {
    if (sourcePath == null) return null;
    final path = await storage.moveFileToEntryDirectory(
      importDirectory: importDirectory,
      entryId: entryId,
      resourceType: resourceType,
      sourcePath: sourcePath,
      preparationArtifacts: preparationArtifacts,
      preparationItemId: preparationItemId,
    );
    return path;
  }

  /// 结果页按钮：清理封面暂存并重置状态。
  Future<void> finishImportSession() async {
    await _cleanupImportTempArtifacts(
      preview: state.preview,
      coverStagingDir: state.coverStagingDir,
    );
    state = _importState(status: ImportStatus.idle);
  }

  Future<void> reset() async {
    await finishImportSession();
  }

  Future<void> _cleanupImportTempArtifacts({
    ImportPreview? preview,
    String? extractedDir,
    String? coverStagingDir,
  }) async {
    // 销毁阶段容器已被标记为 disposed，再读 provider 或 state 都会抛
    // 「already disposed」——那样清理会整个失败，临时产物反而留在磁盘上。
    // 这时改用先前缓存的实例，只清调用方显式传进来的产物。
    // 缓存为空说明这轮压根没导入过，也就没有产物要清。
    final importSvc = _disposed ? _cachedImportService : await _importService();
    if (importSvc == null) return;

    await importSvc.cleanupImportArtifacts(
      preview: preview,
      extractedDir: extractedDir,
      coverStagingDir:
          coverStagingDir ?? (_disposed ? null : state.coverStagingDir),
    );
  }

  Future<void> _cleanupPreview(ImportPreview? preview) async {
    await _cleanupImportTempArtifacts(preview: preview);
  }

  Future<void> _deleteFileIfExists(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
