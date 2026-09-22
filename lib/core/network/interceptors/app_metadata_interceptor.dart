import 'dart:io';

import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Adds the installed app version and target platform to every API request.
///
/// The values are cached after the first request because package metadata does
/// not change during a process lifetime.
class AppMetadataInterceptor extends Interceptor {
  AppMetadataInterceptor({
    Future<PackageInfo> Function()? packageInfo,
    String Function()? platform,
  }) : _packageInfo = packageInfo ?? PackageInfo.fromPlatform,
       _platform = platform ?? _resolvePlatform;

  final Future<PackageInfo> Function() _packageInfo;
  final String Function() _platform;
  Future<PackageInfo>? _cachedPackageInfo;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final info = await (_cachedPackageInfo ??= _packageInfo());
    options.headers['X-App-Version'] = info.version;
    options.headers['X-Platform'] = _platform();
    handler.next(options);
  }

  static String _resolvePlatform() {
    if (Platform.isIOS) {
      return 'ios';
    }
    if (Platform.isAndroid) {
      return 'android';
    }
    return Platform.operatingSystem;
  }
}
