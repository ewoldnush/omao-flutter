import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart' as ph;

import '../../../../core/logging/app_logger.dart';

/// Android 应用内 APK 更新下载（通知栏进度 + 完成后调起安装）。
class AppUpdateDownloadService {
  AppUpdateDownloadService._();

  static final AppUpdateDownloadService instance = AppUpdateDownloadService._();

  static const _apkMimeType = 'application/vnd.android.package-archive';
  static const _directory = 'app_updates';
  static const _taskGroup = 'app_update';

  bool _initialized = false;
  bool _downloadInFlight = false;
  StreamSubscription<TaskUpdate>? _updatesSubscription;

  /// 开始后台下载 APK。成功入队返回 true。
  Future<bool> startApkDownload({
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

    if (_downloadInFlight) {
      AppLogger().info('[AppUpdate] download already in flight, skip enqueue');
      return true;
    }

    await _ensureInitialized();
    await _ensureNotificationPermission();

    final filename = _buildFilename(url, versionLabel);
    final task = DownloadTask(
      url: url,
      filename: filename,
      baseDirectory: BaseDirectory.applicationSupport,
      directory: _directory,
      group: _taskGroup,
      updates: Updates.statusAndProgress,
      retries: 3,
      allowPause: true,
      displayName:
          versionLabel == null || versionLabel.trim().isEmpty
              ? 'OMAO 更新'
              : 'OMAO v${versionLabel.trim()}',
      metaData: 'app_update',
    );

    final enqueued = await FileDownloader().enqueue(task);
    if (enqueued) {
      _downloadInFlight = true;
      AppLogger().info('[AppUpdate] enqueued apk download: $filename');
    } else {
      AppLogger().warning('[AppUpdate] failed to enqueue apk download');
    }
    return enqueued;
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) {
      return;
    }

    FileDownloader().configureNotificationForGroup(
      _taskGroup,
      running: const TaskNotification(
        '正在下载更新',
        '{displayName} {progress}',
      ),
      complete: const TaskNotification(
        '下载完成',
        '点击安装 {displayName}',
      ),
      error: const TaskNotification(
        '下载失败',
        '请稍后在「检查更新」中重试',
      ),
      progressBar: true,
      tapOpensFile: true,
    );

    _updatesSubscription ??= FileDownloader().updates.listen(_onTaskUpdate);
    await FileDownloader().start();
    _initialized = true;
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

    if (update is! TaskStatusUpdate) {
      return;
    }

    switch (update.status) {
      case TaskStatus.complete:
        _downloadInFlight = false;
        await _installApk(update.task);
      case TaskStatus.failed:
      case TaskStatus.canceled:
      case TaskStatus.notFound:
        _downloadInFlight = false;
        AppLogger().warning(
          '[AppUpdate] download ended with status=${update.status}',
        );
      case TaskStatus.enqueued:
      case TaskStatus.running:
      case TaskStatus.waitingToRetry:
      case TaskStatus.paused:
        break;
    }
  }

  Future<void> _installApk(Task task) async {
    try {
      await _ensureInstallPermission();
      final opened = await FileDownloader().openFile(
        task: task,
        mimeType: _apkMimeType,
      );
      if (!opened) {
        AppLogger().warning('[AppUpdate] openFile returned false for apk');
      }
    } catch (error, stackTrace) {
      AppLogger().warning('[AppUpdate] install apk failed: $error');
      AppLogger().debug('[AppUpdate] install stackTrace: $stackTrace');
    }
  }

  Future<void> _ensureInstallPermission() async {
    if (!Platform.isAndroid) {
      return;
    }

    final status = await ph.Permission.requestInstallPackages.status;
    if (status.isGranted) {
      return;
    }

    final result = await ph.Permission.requestInstallPackages.request();
    AppLogger().info('[AppUpdate] install packages permission=$result');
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
}
