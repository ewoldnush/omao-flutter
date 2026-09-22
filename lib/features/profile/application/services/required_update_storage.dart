import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/app_version.dart';

/// 应用级强制更新记录；不得随用户登出或切换而清除。
class RequiredUpdateRecord {
  const RequiredUpdateRecord({
    required this.requiredVersion,
    required this.latestVersion,
    required this.downloadUrl,
    required this.appStoreUrl,
    required this.changelog,
  });

  final String requiredVersion;
  final String latestVersion;
  final String? downloadUrl;
  final String? appStoreUrl;
  final String? changelog;

  AppVersion toAppVersion() => AppVersion(
    version: requiredVersion,
    hasUpdate: true,
    isForceUpdate: true,
    latestVersion: latestVersion,
    downloadUrl: downloadUrl,
    appStoreUrl: appStoreUrl,
    changelog: changelog,
  );

  Map<String, dynamic> toJson() => {
    'requiredVersion': requiredVersion,
    'latestVersion': latestVersion,
    'downloadUrl': downloadUrl,
    'appStoreUrl': appStoreUrl,
    'changelog': changelog,
  };

  static RequiredUpdateRecord? fromJson(Map<String, dynamic> json) {
    final requiredVersion = json['requiredVersion'];
    final latestVersion = json['latestVersion'];
    if (requiredVersion is! String ||
        requiredVersion.trim().isEmpty ||
        latestVersion is! String ||
        latestVersion.trim().isEmpty) {
      return null;
    }
    return RequiredUpdateRecord(
      requiredVersion: requiredVersion.trim(),
      latestVersion: latestVersion.trim(),
      downloadUrl: _optionalString(json['downloadUrl']),
      appStoreUrl: _optionalString(json['appStoreUrl']),
      changelog: _optionalString(json['changelog']),
    );
  }

  static String? _optionalString(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }
}

class RequiredUpdateStorage {
  static const _key = 'app.required_update_record.v1';

  Future<RequiredUpdateRecord?> read() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return RequiredUpdateRecord.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  Future<void> save(RequiredUpdateRecord record) async {
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode(record.toJson()),
    );
  }

  Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(_key);
  }
}
