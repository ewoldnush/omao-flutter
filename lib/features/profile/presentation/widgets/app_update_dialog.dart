import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../domain/models/app_version.dart';

/// 检查更新结果展示。
///
/// - 有新版本：弹更新对话框，"立即更新"按平台跳浏览器或 App Store。
/// - 已是最新：底部 toast 反馈。
/// - 无网络/接口失败：toast 提示。
Future<void> presentAppUpdate(BuildContext context, AppVersion info) async {
  if (!info.hasUpdate) {
    OmaoToast.show(context, '已是最新版本', isSuccess: true);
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
  await _launchUpdateUrl(context, info);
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

Future<void> _launchUpdateUrl(BuildContext context, AppVersion info) async {
  final url = _resolveTargetUrl(info);
  if (url == null) {
    OmaoToast.show(context, '更新链接缺失，请稍后重试', isSuccess: false);
    return;
  }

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

/// Android 用 [AppVersion.downloadUrl]（apk 直链），iOS 用 [AppVersion.appStoreUrl]
/// （itms-apps://… 或 https://apps.apple.com/…）。任何一端缺失时回退到另一字段。
String? _resolveTargetUrl(AppVersion info) {
  final download = info.downloadUrl?.trim();
  final appStore = info.appStoreUrl?.trim();
  if (Platform.isIOS) {
    final candidate = (appStore != null && appStore.isNotEmpty)
        ? appStore
        : (download != null && download.isNotEmpty ? download : null);
    return candidate;
  }
  // Android（以及其它平台）走浏览器下载
  final candidate = (download != null && download.isNotEmpty)
      ? download
      : (appStore != null && appStore.isNotEmpty ? appStore : null);
  return candidate;
}
