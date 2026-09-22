import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

import '../../../../core/logging/app_logger.dart';

enum AppUpdateDownloadStartResult {
  /// 新入队下载。
  started,

  /// 同版本/同链接已在下载中。
  alreadyDownloading,

  /// 缓存中已有有效 APK，已调起安装。
  alreadyDownloaded,

  failed,
}

enum AppUpdateDownloadPhase {
  idle,
  downloading,
  installing,
  installPermissionRequired,
  failed,
}

class AppUpdateDownloadState {
  const AppUpdateDownloadState(this.phase, {this.progress, this.message});

  final AppUpdateDownloadPhase phase;
  final double? progress;
  final String? message;
}

/// Android 应用内 APK 更新下载（通知栏进度 + 完成后调起安装）。
///
/// APK 落在应用缓存目录（`BaseDirectory.temporary` → Android `cacheDir`），
/// 可被「清除缓存」回收；并配套 7 天 TTL 与冷启动清理。
class AppUpdateDownloadService {
  AppUpdateDownloadService._({
    Future<Directory> Function()? temporaryDirectory,
    Future<Directory> Function()? applicationSupportDirectory,
    DateTime Function()? now,
    Future<void> Function(File)? deleteFile,
    String? activeDownloadFilename,
    AppUpdateDownloadPhase initialPhase = AppUpdateDownloadPhase.idle,
  }) : _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory,
       _applicationSupportDirectory =
           applicationSupportDirectory ?? getApplicationSupportDirectory,
       _now = now ?? DateTime.now,
       _deleteFile = deleteFile ?? ((file) => file.delete()),
       _activeDownloadFilename = activeDownloadFilename,
       _lastPhase = initialPhase,
       _currentState = AppUpdateDownloadState(initialPhase);

  static final AppUpdateDownloadService instance = AppUpdateDownloadService._();

  static const _apkMimeType = 'application/vnd.android.package-archive';
  static const _directory = 'app_updates';
  static const _taskGroup = 'app_update';
  static const _activeTaskId = 'app_update_active';
  static const _manifestName = 'current.json';
  static const apkTtl = Duration(days: 7);

  final Future<Directory> Function() _temporaryDirectory;
  final Future<Directory> Function() _applicationSupportDirectory;
  final DateTime Function() _now;
  final Future<void> Function(File) _deleteFile;

  @visibleForTesting
  AppUpdateDownloadService.testable({
    required Future<Directory> Function() temporaryDirectory,
    required Future<Directory> Function() applicationSupportDirectory,
    required DateTime Function() now,
    Future<void> Function(File)? deleteFile,
    String? activeDownloadFilename,
    AppUpdateDownloadPhase initialPhase = AppUpdateDownloadPhase.idle,
  }) : this._(
         temporaryDirectory: temporaryDirectory,
         applicationSupportDirectory: applicationSupportDirectory,
         now: now,
         deleteFile: deleteFile,
         activeDownloadFilename: activeDownloadFilename,
         initialPhase: initialPhase,
       );

  bool _initialized = false;
  String? _activeDownloadUrl;
  String? _activeDownloadVersion;
  String? _activeDownloadFilename;
  bool _installOnComplete = false;
  StreamSubscription<TaskUpdate>? _updatesSubscription;
  final _stateController = StreamController<AppUpdateDownloadState>.broadcast();
  AppUpdateDownloadPhase _lastPhase;
  AppUpdateDownloadState _currentState;

  Stream<AppUpdateDownloadState> get states => _stateController.stream;
  AppUpdateDownloadState get currentState => _currentState;

  void _publishState(
    AppUpdateDownloadPhase phase, {
    double? progress,
    String? message,
  }) {
    _lastPhase = phase;
    _currentState = AppUpdateDownloadState(
      phase,
      progress: progress,
      message: message,
    );
    _stateController.add(_currentState);
  }

  void markInstallIncompleteOnResume() {
    if (_lastPhase != AppUpdateDownloadPhase.installing) return;
    _publishState(AppUpdateDownloadPhase.failed, message: '安装尚未完成，请重试。');
  }

  Future<void> openInstallPermissionSettings() => ph.openAppSettings();

  /// 开始或替换后台 APK 下载；若缓存已有有效包则直接安装。
  Future<AppUpdateDownloadStartResult> startApkDownload({
    required String downloadUrl,
    String? versionLabel,
  }) async {
    if (!Platform.isAndroid) {
      _publishState(AppUpdateDownloadPhase.failed, message: '当前平台不支持 APK 下载');
      return AppUpdateDownloadStartResult.failed;
    }

    final url = downloadUrl.trim();
    if (url.isEmpty) {
      _publishState(AppUpdateDownloadPhase.failed, message: '更新链接无效，请重试');
      return AppUpdateDownloadStartResult.failed;
    }

    final version = versionLabel?.trim();
    await _ensureInitialized();
    await _ensureNotificationPermission();

    // 先从库恢复的 task / DB 回填 in-flight，再清理，避免误删正在下的包。
    await _restoreInFlightFromPersistedState();

    try {
      final info = await PackageInfo.fromPlatform();
      await cleanupStaleApks(installedVersion: info.version);
    } catch (_) {
      // cleanup best-effort
    }

    if (_isSameInFlight(url: url, version: version)) {
      _installOnComplete = true;
      if (_lastPhase != AppUpdateDownloadPhase.downloading) {
        _publishState(AppUpdateDownloadPhase.downloading);
      }
      AppLogger().info(
        '[AppUpdate] reuse in-flight download for same target (memory)',
      );
      return AppUpdateDownloadStartResult.alreadyDownloading;
    }

    final cached = await _resolveCachedApk(url: url, version: version);
    if (cached != null) {
      AppLogger().info('[AppUpdate] using cached apk: ${cached.path}');
      _publishState(AppUpdateDownloadPhase.installing);
      final opened = await _openApkPath(cached.path);
      return opened
          ? AppUpdateDownloadStartResult.alreadyDownloaded
          : AppUpdateDownloadStartResult.failed;
    }

    final completedFile = await _findCompletedApkFile(
      url: url,
      version: version,
    );
    if (completedFile != null) {
      AppLogger().info(
        '[AppUpdate] using completed download record: ${completedFile.path}',
      );
      _publishState(AppUpdateDownloadPhase.installing);
      final opened = await _openApkPath(completedFile.path);
      return opened
          ? AppUpdateDownloadStartResult.alreadyDownloaded
          : AppUpdateDownloadStartResult.failed;
    }

    final existing = await _findPersistedActiveTask();
    if (existing != null) {
      if (_taskMatchesTarget(existing, url: url, version: version)) {
        _adoptInFlightTask(existing, installOnComplete: true);
        AppLogger().info(
          '[AppUpdate] reuse persisted download for same url/version',
        );
        return AppUpdateDownloadStartResult.alreadyDownloading;
      }

      AppLogger().info(
        '[AppUpdate] cancel different download before enqueue: '
        'existingUrl=${existing.url}',
      );
      await FileDownloader().cancelTaskWithId(_activeTaskId);
      _clearActiveDownload();
      _installOnComplete = false;
    }

    final filename = _buildFilename(url, version);
    await _cleanupDirectoryKeep(keepFilename: filename);

    final task = DownloadTask(
      taskId: _activeTaskId,
      url: url,
      filename: filename,
      baseDirectory: BaseDirectory.temporary,
      directory: _directory,
      group: _taskGroup,
      updates: Updates.statusAndProgress,
      retries: 3,
      allowPause: true,
      displayName:
          version == null || version.isEmpty ? 'OMAO 更新' : 'OMAO v$version',
      metaData: _encodeMeta(url: url, version: version),
    );

    final enqueued = await FileDownloader().enqueue(task);
    if (enqueued) {
      _activeDownloadUrl = url;
      _activeDownloadVersion = version;
      _activeDownloadFilename = filename;
      _installOnComplete = true;
      await _writeManifest(
        url: url,
        version: version,
        filename: filename,
        completed: false,
      );
      AppLogger().info('[AppUpdate] enqueued apk download: $filename');
      _publishState(AppUpdateDownloadPhase.downloading, progress: 0);
      return AppUpdateDownloadStartResult.started;
    }

    AppLogger().warning('[AppUpdate] failed to enqueue apk download');
    _publishState(AppUpdateDownloadPhase.failed, message: '无法开始下载，请重试');
    return AppUpdateDownloadStartResult.failed;
  }

  /// 是否已有同 url + version 的进行中下载。
  ///
  /// 命中时会回填内存态，并打开「完成后自动安装」，供冷启动自动检查跳过弹窗。
  Future<bool> isDownloadingTarget({
    required String downloadUrl,
    String? versionLabel,
  }) async {
    if (!Platform.isAndroid) {
      return false;
    }

    final url = downloadUrl.trim();
    if (url.isEmpty) {
      return false;
    }
    final version = versionLabel?.trim();

    await _ensureInitialized();
    await _restoreInFlightFromPersistedState();

    if (_isSameInFlight(url: url, version: version)) {
      _installOnComplete = true;
      return true;
    }

    final existing = await _findPersistedActiveTask();
    if (existing != null &&
        _taskMatchesTarget(existing, url: url, version: version)) {
      _adoptInFlightTask(existing, installOnComplete: true);
      return true;
    }

    return false;
  }

  /// 冷启动 / 检查前清理过期或已过时 APK。
  Future<int> cleanupStaleApks({required String installedVersion}) async {
    var deleted = 0;
    deleted += await _cleanupOneRoot(
      await _cacheUpdatesDirectory(),
      installedVersion: installedVersion,
    );
    // 兼容旧版落在 applicationSupport 的包。
    deleted += await _cleanupOneRoot(
      await _legacySupportUpdatesDirectory(),
      installedVersion: installedVersion,
    );
    if (deleted > 0) {
      AppLogger().info('[AppUpdate] cleaned $deleted stale apk artifact(s)');
    }
    return deleted;
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) {
      return;
    }

    FileDownloader().configureNotificationForGroup(
      _taskGroup,
      running: const TaskNotification('正在下载更新', '{displayName} {progress}'),
      complete: const TaskNotification('下载完成', '点击安装 {displayName}'),
      error: const TaskNotification('下载失败', '请稍后在「检查更新」中重试'),
      progressBar: true,
      tapOpensFile: true,
    );

    _updatesSubscription ??= FileDownloader().updates.listen(_onTaskUpdate);
    // 保持库默认：resumeFromBackground + rescheduleKilledTasks。
    await FileDownloader().start();
    await _restoreInFlightFromPersistedState();
    _initialized = true;
  }

  /// 进程恢复后，从原生队列 / DB / manifest 回填 in-flight 内存态。
  Future<void> _restoreInFlightFromPersistedState() async {
    if (_activeDownloadUrl != null && _activeDownloadUrl!.isNotEmpty) {
      return;
    }

    final task = await _findPersistedActiveTask();
    if (task == null) {
      return;
    }

    _adoptInFlightTask(task, installOnComplete: false);
    AppLogger().info(
      '[AppUpdate] restored in-flight from persisted task: '
      'url=$_activeDownloadUrl version=$_activeDownloadVersion',
    );
  }

  /// 库中已 complete 且文件仍在的有效包（杀进程后内存态丢失时兜底）。
  Future<File?> _findCompletedApkFile({
    required String url,
    String? version,
  }) async {
    try {
      final record = await FileDownloader().database.recordForId(_activeTaskId);
      if (record == null || record.status != TaskStatus.complete) {
        return null;
      }
      if (!_taskMatchesTarget(record.task, url: url, version: version)) {
        return null;
      }
      final path = await record.task.filePath();
      final file = File(path);
      if (!await file.exists()) {
        return null;
      }
      final age = _now().difference((await file.stat()).modified);
      if (age > apkTtl) {
        return null;
      }
      return file;
    } catch (error, stackTrace) {
      AppLogger().warning('[AppUpdate] findCompletedApkFile failed: $error');
      AppLogger().debug(
        '[AppUpdate] findCompletedApkFile stackTrace: $stackTrace',
      );
      return null;
    }
  }

  Future<Task?> _findPersistedActiveTask() async {
    final running = await FileDownloader().taskForId(_activeTaskId);
    if (running != null) {
      return running;
    }

    try {
      final record = await FileDownloader().database.recordForId(_activeTaskId);
      if (record == null) {
        return null;
      }
      const activeStatuses = {
        TaskStatus.enqueued,
        TaskStatus.running,
        TaskStatus.waitingToRetry,
        TaskStatus.paused,
      };
      if (!activeStatuses.contains(record.status)) {
        return null;
      }
      return record.task;
    } catch (error, stackTrace) {
      AppLogger().warning('[AppUpdate] recordForId failed: $error');
      AppLogger().debug('[AppUpdate] recordForId stackTrace: $stackTrace');
      return null;
    }
  }

  void _adoptInFlightTask(Task task, {required bool installOnComplete}) {
    final meta = _decodeMeta(task.metaData);
    final metaUrl = (meta?['url'] as String?)?.trim();
    final metaVersion = (meta?['version'] as String?)?.trim();

    _activeDownloadUrl =
        (metaUrl != null && metaUrl.isNotEmpty) ? metaUrl : task.url.trim();
    _activeDownloadVersion =
        (metaVersion != null && metaVersion.isNotEmpty)
            ? metaVersion
            : _versionFromFilename(task.filename);
    _activeDownloadFilename = task.filename;
    _installOnComplete = installOnComplete;
    _publishState(AppUpdateDownloadPhase.downloading);
  }

  bool _taskMatchesTarget(Task task, {required String url, String? version}) {
    final meta = _decodeMeta(task.metaData);
    final taskUrl =
        ((meta?['url'] as String?)?.trim().isNotEmpty ?? false)
            ? (meta!['url'] as String).trim()
            : task.url.trim();
    if (taskUrl != url) {
      return false;
    }

    final nextVersion = version?.trim();
    if (nextVersion == null || nextVersion.isEmpty) {
      return true;
    }

    final taskVersion =
        ((meta?['version'] as String?)?.trim().isNotEmpty ?? false)
            ? (meta!['version'] as String).trim()
            : _versionFromFilename(task.filename);
    if (taskVersion == null || taskVersion.isEmpty) {
      return true;
    }
    return taskVersion == nextVersion;
  }

  Future<void> _ensureNotificationPermission() async {
    const permissionType = PermissionType.notifications;
    var status = await FileDownloader().permissions.status(permissionType);
    if (status == PermissionStatus.granted) {
      return;
    }
    status = await FileDownloader().permissions.request(permissionType);
    AppLogger().info('[AppUpdate] notification permission=$status');
  }

  Future<void> _onTaskUpdate(TaskUpdate update) async {
    if (update.task.group != _taskGroup) {
      return;
    }

    if (update is TaskProgressUpdate) {
      _publishState(
        AppUpdateDownloadPhase.downloading,
        progress: update.progress,
      );
      return;
    }

    if (update is! TaskStatusUpdate) {
      return;
    }

    switch (update.status) {
      case TaskStatus.complete:
        _publishState(AppUpdateDownloadPhase.installing);
        final shouldInstall = _installOnComplete;
        final url = _activeDownloadUrl;
        final version = _activeDownloadVersion;
        _installOnComplete = false;
        _clearActiveDownload();
        await _writeManifest(
          url: url,
          version: version,
          filename: update.task.filename,
          completed: true,
        );
        if (shouldInstall) {
          await _installApk(update.task);
        } else {
          AppLogger().info(
            '[AppUpdate] ignore complete without user-initiated download',
          );
        }
      case TaskStatus.failed:
      case TaskStatus.canceled:
      case TaskStatus.notFound:
        _installOnComplete = false;
        _clearActiveDownload();
        AppLogger().warning(
          '[AppUpdate] download ended with status=${update.status}',
        );
        _publishState(AppUpdateDownloadPhase.failed, message: '下载失败，请重试');
      case TaskStatus.enqueued:
      case TaskStatus.running:
      case TaskStatus.waitingToRetry:
      case TaskStatus.paused:
        _publishState(AppUpdateDownloadPhase.downloading);
        break;
    }
  }

  Future<void> _installApk(Task task) async {
    try {
      if (!await _ensureInstallPermission()) {
        _publishState(
          AppUpdateDownloadPhase.installPermissionRequired,
          message: '请允许安装未知来源应用后重试。',
        );
        return;
      }
      final opened = await FileDownloader().openFile(
        task: task,
        mimeType: _apkMimeType,
      );
      if (!opened) {
        AppLogger().warning('[AppUpdate] openFile returned false for apk');
        _publishState(AppUpdateDownloadPhase.failed, message: '无法打开安装程序，请重试');
      }
    } catch (error, stackTrace) {
      AppLogger().warning('[AppUpdate] install apk failed: $error');
      AppLogger().debug('[AppUpdate] install stackTrace: $stackTrace');
      _publishState(AppUpdateDownloadPhase.failed, message: '无法打开安装程序，请重试');
    }
  }

  Future<bool> _openApkPath(String filePath) async {
    try {
      if (!await _ensureInstallPermission()) {
        _publishState(
          AppUpdateDownloadPhase.installPermissionRequired,
          message: '请允许安装未知来源应用后重试。',
        );
        return false;
      }
      final opened = await FileDownloader().openFile(
        filePath: filePath,
        mimeType: _apkMimeType,
      );
      if (!opened) {
        AppLogger().warning(
          '[AppUpdate] openFile returned false for path=$filePath',
        );
        _publishState(AppUpdateDownloadPhase.failed, message: '无法打开安装程序，请重试');
      }
      return opened;
    } catch (error, stackTrace) {
      AppLogger().warning('[AppUpdate] open apk path failed: $error');
      AppLogger().debug('[AppUpdate] open path stackTrace: $stackTrace');
      _publishState(AppUpdateDownloadPhase.failed, message: '无法打开安装程序，请重试');
      return false;
    }
  }

  Future<bool> _ensureInstallPermission() async {
    if (!Platform.isAndroid) {
      return false;
    }

    final status = await ph.Permission.requestInstallPackages.status;
    if (status.isGranted) {
      return true;
    }

    final result = await ph.Permission.requestInstallPackages.request();
    AppLogger().info('[AppUpdate] install packages permission=$result');
    return result.isGranted;
  }

  Future<File?> _resolveCachedApk({
    required String url,
    String? version,
  }) async {
    final dir = await _cacheUpdatesDirectory();
    if (!await dir.exists()) {
      return null;
    }

    final manifest = await _readManifest(dir);

    // 后端链接常不带版本号（如 omao-release-latest.apk），优先按 manifest 落盘名查找。
    final manifestFilename = (manifest?['filename'] as String?)?.trim();
    if (manifest != null &&
        manifestFilename != null &&
        manifestFilename.isNotEmpty &&
        _manifestMatchesTarget(manifest, url: url, version: version)) {
      final manifestFile = File(p.join(dir.path, manifestFilename));
      if (await manifestFile.exists()) {
        final stat = await manifestFile.stat();
        final age = _now().difference(stat.modified);
        if (age <= apkTtl) {
          return manifestFile;
        }
        AppLogger().info(
          '[AppUpdate] manifest apk expired age=${age.inDays}d '
          'path=${manifestFile.path}',
        );
      }
    }

    final filename = _buildFilename(url, version);
    final file = File(p.join(dir.path, filename));
    if (!await file.exists()) {
      return null;
    }

    final stat = await file.stat();
    final age = _now().difference(stat.modified);
    if (age > apkTtl) {
      AppLogger().info(
        '[AppUpdate] cached apk expired age=${age.inDays}d path=${file.path}',
      );
      return null;
    }

    if (manifest != null &&
        !_manifestMatchesTarget(manifest, url: url, version: version)) {
      AppLogger().info(
        '[AppUpdate] cached apk manifest mismatch, will re-download',
      );
      return null;
    }

    return file;
  }

  @visibleForTesting
  Future<File?> resolveCachedApkForTesting({
    required String url,
    String? version,
  }) => _resolveCachedApk(url: url, version: version);

  bool _manifestMatchesTarget(
    Map<String, dynamic> manifest, {
    required String url,
    String? version,
  }) {
    final sameUrl = (manifest['url'] as String?)?.trim() == url;
    if (!sameUrl) {
      return false;
    }
    final nextVersion = version?.trim();
    if (nextVersion == null || nextVersion.isEmpty) {
      return true;
    }
    return (manifest['version'] as String?)?.trim() == nextVersion;
  }

  Future<int> _cleanupOneRoot(
    Directory dir, {
    required String installedVersion,
  }) async {
    if (!await dir.exists()) {
      return 0;
    }

    var deleted = 0;
    final keepActive = _activeDownloadVersion;
    final keepFilename = _activeDownloadFilename;
    final now = _now();
    final manifest = await _readManifest(dir);
    final manifestFilename = (manifest?['filename'] as String?)?.trim();
    final manifestVersion = (manifest?['version'] as String?)?.trim();

    await for (final entity in dir.list(recursive: false)) {
      if (entity is! File) {
        continue;
      }
      final name = p.basename(entity.path);
      if (!name.toLowerCase().endsWith('.apk')) {
        continue;
      }

      if (keepFilename != null &&
          keepFilename.isNotEmpty &&
          name == keepFilename) {
        continue;
      }

      final isActiveTarget =
          keepActive != null &&
          keepActive.isNotEmpty &&
          (keepActive == _resolveApkVersion(name, manifest) ||
              (manifestFilename == name && manifestVersion == keepActive));
      if (isActiveTarget) {
        continue;
      }

      if (!_shouldDeleteStaleApk(
        filename: name,
        installedVersion: installedVersion,
        manifest: manifest,
        modifiedAt: (await entity.stat()).modified,
        now: now,
      )) {
        continue;
      }

      try {
        await _deleteFile(entity);
        deleted++;
      } catch (error, stackTrace) {
        AppLogger().warning(
          '[AppUpdate] failed to delete stale apk: ${entity.path} error=$error',
        );
        AppLogger().debug('[AppUpdate] delete stackTrace: $stackTrace');
      }
    }

    deleted += await _cleanupOrphanManifest(dir, manifest: manifest);

    return deleted;
  }

  /// 删除无对应 APK 的 manifest，避免「有清单无包」误导后续逻辑。
  Future<int> _cleanupOrphanManifest(
    Directory dir, {
    Map<String, dynamic>? manifest,
  }) async {
    if (manifest == null) {
      return 0;
    }
    final manifestFilename = (manifest['filename'] as String?)?.trim();
    if (manifestFilename == null || manifestFilename.isEmpty) {
      return 0;
    }
    final apkFile = File(p.join(dir.path, manifestFilename));
    if (await apkFile.exists()) {
      return 0;
    }
    final manifestFile = File(p.join(dir.path, _manifestName));
    if (!await manifestFile.exists()) {
      return 0;
    }
    try {
      await _deleteFile(manifestFile);
      AppLogger().info(
        '[AppUpdate] removed orphan manifest (apk missing: $manifestFilename)',
      );
      return 1;
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[AppUpdate] failed to delete orphan manifest: $error',
      );
      AppLogger().debug('[AppUpdate] orphan manifest stackTrace: $stackTrace');
      return 0;
    }
  }

  bool _shouldDeleteStaleApk({
    required String filename,
    required String installedVersion,
    required Map<String, dynamic>? manifest,
    required DateTime modifiedAt,
    required DateTime now,
  }) {
    final age = now.difference(modifiedAt);
    if (age > apkTtl) {
      return true;
    }

    final resolvedVersion = _resolveApkVersion(filename, manifest);
    if (resolvedVersion != null) {
      return !_isNewerVersion(resolvedVersion, installedVersion);
    }

    // 文件名不含 semver（如 omao-release-latest.apk）时，不按文件名误删。
    return false;
  }

  /// 解析 APK 对应业务版本：manifest 优先，其次文件名中的 semver。
  String? _resolveApkVersion(String filename, Map<String, dynamic>? manifest) {
    final manifestFilename = (manifest?['filename'] as String?)?.trim();
    final manifestVersion = (manifest?['version'] as String?)?.trim();
    if (manifestFilename == filename &&
        manifestVersion != null &&
        manifestVersion.isNotEmpty &&
        _looksLikeSemver(manifestVersion)) {
      return manifestVersion;
    }
    return _versionFromFilename(filename);
  }

  bool _looksLikeSemver(String version) {
    return RegExp(r'^\d+(\.\d+)*$').hasMatch(version.trim());
  }

  Future<void> _cleanupDirectoryKeep({required String keepFilename}) async {
    final dir = await _cacheUpdatesDirectory();
    if (!await dir.exists()) {
      return;
    }

    await for (final entity in dir.list(recursive: false)) {
      if (entity is! File) {
        continue;
      }
      final name = p.basename(entity.path);
      if (name == keepFilename || name == _manifestName) {
        continue;
      }
      if (!name.toLowerCase().endsWith('.apk')) {
        continue;
      }
      try {
        await _deleteFile(entity);
      } catch (_) {
        // ignore
      }
    }
  }

  Future<Directory> _cacheUpdatesDirectory() async {
    final root = await _temporaryDirectory();
    return Directory(p.join(root.path, _directory));
  }

  Future<Directory> _legacySupportUpdatesDirectory() async {
    final root = await _applicationSupportDirectory();
    return Directory(p.join(root.path, _directory));
  }

  Future<void> _writeManifest({
    required String? url,
    required String? version,
    required String filename,
    required bool completed,
  }) async {
    try {
      final dir = await _cacheUpdatesDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final file = File(p.join(dir.path, _manifestName));
      await file.writeAsString(
        jsonEncode({
          'url': url,
          'version': version,
          'filename': filename,
          'completed': completed,
          'updatedAt': _now().toIso8601String(),
        }),
      );
    } catch (error, stackTrace) {
      AppLogger().warning('[AppUpdate] write manifest failed: $error');
      AppLogger().debug('[AppUpdate] manifest stackTrace: $stackTrace');
    }
  }

  Future<Map<String, dynamic>?> _readManifest(Directory dir) async {
    try {
      final file = File(p.join(dir.path, _manifestName));
      if (!await file.exists()) {
        return null;
      }
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {
      // ignore corrupt manifest
    }
    return null;
  }

  void _clearActiveDownload() {
    _activeDownloadUrl = null;
    _activeDownloadVersion = null;
    _activeDownloadFilename = null;
  }

  bool _isSameInFlight({required String url, String? version}) {
    final activeUrl = _activeDownloadUrl?.trim();
    final activeVersion = _activeDownloadVersion?.trim();
    final nextVersion = version?.trim();
    if (activeUrl == null || activeUrl.isEmpty) {
      return false;
    }
    if (activeUrl != url) {
      return false;
    }
    if (activeVersion == null ||
        activeVersion.isEmpty ||
        nextVersion == null ||
        nextVersion.isEmpty) {
      return true;
    }
    return activeVersion == nextVersion;
  }

  String _encodeMeta({required String url, String? version}) {
    return jsonEncode({'url': url, 'version': version});
  }

  Map<String, dynamic>? _decodeMeta(String? raw) {
    final text = raw?.trim();
    if (text == null || text.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {
      // ignore
    }
    return null;
  }

  String _buildFilename(String url, String? versionLabel) {
    final fromUrl = p.basename(Uri.tryParse(url)?.path ?? '');
    if (fromUrl.toLowerCase().endsWith('.apk') && !fromUrl.contains('..')) {
      return fromUrl;
    }

    final version = versionLabel?.trim();
    if (version != null && version.isNotEmpty) {
      final safe = version.replaceAll(RegExp(r'[^\w.\-]'), '_');
      return 'omao-$safe.apk';
    }
    return 'omao-update.apk';
  }

  String? _versionFromFilename(String filename) {
    final match = RegExp(
      r'^omao-(.+)\.apk$',
      caseSensitive: false,
    ).firstMatch(filename);
    final candidate = match?.group(1)?.trim();
    if (candidate == null || candidate.isEmpty) {
      return null;
    }
    if (!_looksLikeSemver(candidate)) {
      return null;
    }
    return candidate;
  }

  /// latest > current 时返回 true。
  bool _isNewerVersion(String latest, String current) {
    final latestParts =
        latest.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final currentParts =
        current.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final length =
        latestParts.length > currentParts.length
            ? latestParts.length
            : currentParts.length;
    for (var i = 0; i < length; i++) {
      final l = i < latestParts.length ? latestParts[i] : 0;
      final c = i < currentParts.length ? currentParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }
}
