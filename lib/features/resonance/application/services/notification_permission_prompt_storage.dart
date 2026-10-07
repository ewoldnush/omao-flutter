import 'dart:async';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists the user's choice to suppress notification-permission prompts.
///
/// The suppression is scoped to both the authenticated account and the
/// installed app version. Notification permission itself is never controlled
/// by this class; it only controls whether the explanatory prompt is shown.
class NotificationPermissionPromptStorage {
  static const _keyPrefix =
      'notification_permission_prompt_suppressed_version.';

  static Future<String>? _appVersionFuture;

  NotificationPermissionPromptStorage({Future<String> Function()? appVersion})
    : _appVersionProvider = appVersion;

  final Future<String> Function()? _appVersionProvider;

  Future<bool> isSuppressedForAccount(String accountId) async {
    final normalizedAccountId = accountId.trim();
    if (normalizedAccountId.isEmpty) return false;

    final prefs = await SharedPreferences.getInstance();
    final key = _keyFor(normalizedAccountId);
    final storedVersion = prefs.getString(key);
    if (storedVersion == null) return false;

    final currentVersion = await _appVersion();
    if (storedVersion != currentVersion) {
      await prefs.remove(key);
      return false;
    }
    return true;
  }

  Future<void> suppressForAccount(String accountId) async {
    final normalizedAccountId = accountId.trim();
    if (normalizedAccountId.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyFor(normalizedAccountId), await _appVersion());
  }

  Future<void> clearForAccount(String accountId) async {
    final normalizedAccountId = accountId.trim();
    if (normalizedAccountId.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyFor(normalizedAccountId));
  }

  String _keyFor(String accountId) {
    return '$_keyPrefix${Uri.encodeComponent(accountId)}';
  }

  Future<String> _appVersion() {
    final provider = _appVersionProvider;
    if (provider != null) return provider();
    return _appVersionFuture ??= PackageInfo.fromPlatform().then((info) {
      final version = info.version.trim();
      final buildNumber = info.buildNumber.trim();
      if (buildNumber.isEmpty) return version;
      return '$version+$buildNumber';
    });
  }
}
