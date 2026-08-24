import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../application/services/app_update_download_service.dart';
import '../../domain/models/app_version.dart';

/// 检查更新结果展示。
///
/// - 有新版本：弹更新对话框；Android 后台下载 APK（通知栏进度），iOS 跳 App Store。
/// - 已是最新：默认底部 toast；自动检查时可关闭提示。
/// - 无网络/接口失败：由调用方决定是否 toast。
Future<void> presentAppUpdate(
  BuildContext context,
  AppVersion info, {
  bool notifyWhenUpToDate = true,
}) async {
  if (!info.hasUpdate) {
    if (notifyWhenUpToDate) {
      OmaoToast.show(context, '已是最新版本', isSuccess: true);
    }
    return;
  }

  final confirmed = await showOmaoConfirmDialog(
    context,
    title: _dialogTitle(info),
    message: _dialogMessage(info),
    cancelLabel: '稍后再说',
    confirmLabel: '立即更新',
    confirmFilled: true,
    barrierDismissible: true,
    messageAlign: TextAlign.left,
  );

  if (confirmed != true || !context.mounted) return;
  await _startUpdate(context, info);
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

Future<void> _startUpdate(BuildContext context, AppVersion info) async {
  if (Platform.isAndroid) {
    await _startAndroidApkDownload(context, info);
    return;
  }
  await _launchUpdateUrl(context, info);
}

Future<void> _startAndroidApkDownload(
  BuildContext context,
  AppVersion info,
) async {
  final url = _resolveAndroidDownloadUrl(info);
  if (url == null) {
    OmaoToast.show(context, '更新链接缺失，请稍后重试', isSuccess: false);
    return;
  }

  // 商店协议仍跳外部；http(s) APK/直链一律走后台下载，不再打开浏览器。
  if (!_isHttpUrl(url)) {
    await _launchExternalUrl(context, url);
    return;
  }

  try {
    AppLogger().info('[Profile] start android apk download url=$url');
    final started = await AppUpdateDownloadService.instance.startApkDownload(
      downloadUrl: url,
      versionLabel: info.latestVersion,
    );
    if (!context.mounted) return;
    if (started) {
      OmaoToast.show(context, '已开始下载，可在通知栏查看进度', isSuccess: true);
    } else {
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

/// Android：优先 downloadUrl，其次可用的 http(s) appStoreUrl。
String? _resolveAndroidDownloadUrl(AppVersion info) {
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

/// iOS 优先 [AppVersion.appStoreUrl]；其它平台优先 [AppVersion.downloadUrl]。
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
