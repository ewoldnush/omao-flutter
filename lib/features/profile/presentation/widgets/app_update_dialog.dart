import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../application/services/app_update_download_service.dart';
import '../../domain/models/app_version.dart';

enum AppUpdateTargetPlatform { android, ios, other }

typedef AppUpdateStartAction =
    Future<void> Function(BuildContext context, AppVersion info);

/// 展示更新确认对话框。返回 `true` 表示用户选择立即更新。
Future<bool?> showAppUpdateConfirmDialog(
  BuildContext context,
  AppVersion info,
) {
  return showOmaoConfirmDialog(
    context,
    title: _dialogTitle(info),
    message: _dialogMessage(info),
    cancelLabel: '稍后再说',
    confirmLabel: '立即更新',
    confirmFilled: true,
    barrierDismissible: true,
    messageAlign: TextAlign.left,
  );
}

/// 根据 [AppVersion] 启动更新（Android 后台下载 / iOS 外链）。
Future<void> startUpdateDownload(
  BuildContext context,
  AppVersion info, {
  AppUpdateTargetPlatform? platform,
  AppUpdateStartAction? onAndroid,
  AppUpdateStartAction? onExternal,
}) async {
  final targetPlatform = platform ?? _currentTargetPlatform();
  if (targetPlatform == AppUpdateTargetPlatform.android) {
    await (onAndroid ?? _startAndroidApkDownload)(context, info);
    return;
  }
  await (onExternal ?? _launchUpdateUrl)(context, info);
}

AppUpdateTargetPlatform _currentTargetPlatform() {
  if (Platform.isAndroid) return AppUpdateTargetPlatform.android;
  if (Platform.isIOS) return AppUpdateTargetPlatform.ios;
  return AppUpdateTargetPlatform.other;
}

String _dialogTitle(AppVersion info) {
  final latest = info.latestVersion?.trim();
  if (latest == null || latest.isEmpty) return '发现新版本';
  return '发现新版本 v$latest';
}

String _dialogMessage(AppVersion info) {
  final changelog = info.changelog?.trim();
  if (changelog != null && changelog.isNotEmpty) return changelog;
  return '我们对应用做了一些改进，建议立即更新到最新版本。';
}

Future<void> _startAndroidApkDownload(
  BuildContext context,
  AppVersion info,
) async {
  final url = resolveAndroidDownloadUrl(info);
  if (url == null) {
    OmaoToast.show(context, '更新链接缺失，请稍后重试', isSuccess: false);
    return;
  }

  if (!_isHttpUrl(url)) {
    await _launchExternalUrl(context, url);
    return;
  }

  try {
    AppLogger().info('[Profile] start android apk download url=$url');
    final result = await AppUpdateDownloadService.instance.startApkDownload(
      downloadUrl: url,
      versionLabel: info.latestVersion,
    );
    if (!context.mounted) return;

    switch (result) {
      case AppUpdateDownloadStartResult.started:
        OmaoToast.show(context, '已开始下载，可在通知栏查看进度', isSuccess: true);
      case AppUpdateDownloadStartResult.alreadyDownloading:
        OmaoToast.show(context, '正在下载中，可在通知栏查看进度', isSuccess: true);
      case AppUpdateDownloadStartResult.alreadyDownloaded:
        OmaoToast.show(context, '安装包已就绪，正在打开安装程序', isSuccess: true);
      case AppUpdateDownloadStartResult.failed:
        OmaoToast.show(context, '无法开始下载，请稍后重试', isSuccess: false);
    }
  } catch (error, stackTrace) {
    AppLogger().warning('[Profile] start apk download failed: $error');
    AppLogger().debug('[Profile] apk download stackTrace: $stackTrace');
    if (context.mounted) {
      OmaoToast.show(context, '无法开始下载，请稍后重试', isSuccess: false);
    }
  }
}

Future<void> _launchUpdateUrl(BuildContext context, AppVersion info) async {
  final url = _resolveTargetUrl(info);
  if (url == null) {
    OmaoToast.show(context, '更新链接缺失，请稍后重试', isSuccess: false);
    return;
  }
  await _launchExternalUrl(context, url);
}

Future<void> _launchExternalUrl(BuildContext context, String url) async {
  try {
    final uri = Uri.parse(url);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      OmaoToast.show(context, '无法打开更新链接', isSuccess: false);
    }
  } catch (error, stackTrace) {
    AppLogger().warning('[Profile] launch update url failed: $error');
    AppLogger().debug('[Profile] launch update stackTrace: $stackTrace');
    if (context.mounted) {
      OmaoToast.show(context, '无法打开更新链接', isSuccess: false);
    }
  }
}

String? resolveAndroidDownloadUrl(AppVersion info) {
  final download = info.downloadUrl?.trim();
  if (download != null && download.isNotEmpty) {
    return download;
  }
  final appStore = info.appStoreUrl?.trim();
  if (appStore != null && appStore.isNotEmpty && _isHttpUrl(appStore)) {
    return appStore;
  }
  return null;
}

bool _isHttpUrl(String url) {
  final scheme = Uri.tryParse(url)?.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https';
}

String? _resolveTargetUrl(AppVersion info) {
  final download = info.downloadUrl?.trim();
  final appStore = info.appStoreUrl?.trim();
  if (Platform.isIOS) {
    final candidate =
        (appStore != null && appStore.isNotEmpty)
            ? appStore
            : (download != null && download.isNotEmpty ? download : null);
    return candidate;
  }
  final candidate =
      (download != null && download.isNotEmpty)
          ? download
          : (appStore != null && appStore.isNotEmpty ? appStore : null);
  return candidate;
}
