import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../network/api_endpoints.dart';
import '../network/interceptors/app_metadata_interceptor.dart';
import '../storage/token_storage.dart';

/// Sends a small, sanitized diagnostic record to the first-party API.
///
/// The endpoint is deliberately feature-gated until the server-side contract
/// is deployed. It uses a dedicated Dio instance, but sends only when a
/// current session token is available; an error-report failure can therefore
/// neither trigger logout nor recursively report itself.
class ClientErrorReporter {
  ClientErrorReporter({
    Dio? dio,
    Future<PackageInfo> Function()? packageInfo,
    Future<ErrorDeviceMetadata> Function()? deviceMetadata,
    Future<String?> Function()? sessionToken,
  }) : _dio = dio ?? _newDio(),
       _packageInfo = packageInfo ?? PackageInfo.fromPlatform,
       _deviceMetadata = deviceMetadata ?? _loadDeviceMetadata,
       _sessionToken = sessionToken ?? TokenStorage().getToken;

  static const enabled = bool.fromEnvironment('OMAO_ENABLE_CLIENT_ERROR_LOGS');
  static const _maximumReportsPerLaunch = 5;

  static ClientErrorReporter? _installed;
  static FlutterExceptionHandler? _previousFlutterErrorHandler;
  static bool Function(Object error, StackTrace stackTrace)?
  _previousPlatformErrorHandler;

  final Dio _dio;
  final Future<PackageInfo> Function() _packageInfo;
  final Future<ErrorDeviceMetadata> Function() _deviceMetadata;
  final Future<String?> Function() _sessionToken;
  final Set<String> _reportedFingerprints = <String>{};
  var _reportCount = 0;

  static bool get isInstalled => _installed != null;

  static void install({bool? enabledOverride, ClientErrorReporter? reporter}) {
    if (!(enabledOverride ?? enabled) || _installed != null) return;
    _installed = reporter ?? ClientErrorReporter();
    _installed!._installHandlers();
  }

  static void uninstallForTesting() {
    if (_installed == null) return;
    FlutterError.onError = _previousFlutterErrorHandler;
    PlatformDispatcher.instance.onError = _previousPlatformErrorHandler;
    _previousFlutterErrorHandler = null;
    _previousPlatformErrorHandler = null;
    _installed = null;
  }

  static void reportUncaught(Object error, StackTrace stackTrace) {
    unawaited(
      _installed?.report(
            error: error,
            stackTrace: stackTrace,
            eventType: 'uncaught_error',
          ) ??
          Future<void>.value(),
    );
  }

  void _installHandlers() {
    _previousFlutterErrorHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      _previousFlutterErrorHandler?.call(details);
      unawaited(
        report(
          error: details.exception,
          stackTrace: details.stack ?? StackTrace.empty,
          eventType: 'flutter_exception',
        ),
      );
    };

    _previousPlatformErrorHandler = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stackTrace) {
      unawaited(
        report(
          error: error,
          stackTrace: stackTrace,
          eventType: 'platform_error',
        ),
      );
      return _previousPlatformErrorHandler?.call(error, stackTrace) ?? true;
    };
  }

  Future<void> report({
    required Object error,
    required StackTrace stackTrace,
    required String eventType,
  }) async {
    final token = await _loadSessionToken();
    if (token == null) return;

    try {
      if (_reportCount >= _maximumReportsPerLaunch) return;
      final errorCode = _safeErrorCode(error.runtimeType.toString());
      // Exception messages routinely embed server responses, request payloads,
      // and user-entered text. Never upload or inspect the original message.
      final summary = 'Unhandled $errorCode';
      final fingerprint = '$eventType|$errorCode';
      if (!_reportedFingerprints.add(fingerprint)) return;
      _reportCount++;

      final values = await Future.wait<Object>([
        _packageInfo(),
        _deviceMetadata(),
      ]);
      final app = values[0] as PackageInfo;
      final device = values[1] as ErrorDeviceMetadata;
      await _dio.post<void>(
        ApiEndpoints.clientErrorLogs,
        options: Options(
          headers: {'satoken': token, 'Cookie': 'satoken=$token'},
        ),
        data: {
          'v': 1,
          'occurredAt': DateTime.now().toUtc().toIso8601String(),
          'eventType': eventType,
          'errorCode': errorCode,
          'message': summary,
          'stackTrace': _safeStackTrace(stackTrace),
          'app': {'version': app.version, 'build': app.buildNumber},
          'device': device.toJson(),
        },
      );
    } catch (_) {
      // Diagnostics must never affect the user-visible error path.
    }
  }

  Future<String?> _loadSessionToken() async {
    try {
      final token = (await _sessionToken())?.trim();
      if (token == null || token.isEmpty) return null;
      // Reject header-injection characters even if local storage is corrupt.
      if (token.runes.any((rune) => rune < 0x20 || rune == 0x7f)) return null;
      return token;
    } catch (_) {
      return null;
    }
  }

  static Dio _newDio() {
    final dio = Dio(
      BaseOptions(
        baseUrl: ApiEndpoints.baseUrl,
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        headers: const {'Content-Type': 'application/json'},
      ),
    );
    dio.interceptors.add(AppMetadataInterceptor());
    return dio;
  }

  static Future<ErrorDeviceMetadata> _loadDeviceMetadata() async {
    var brand = 'unknown';
    var model = 'unknown';
    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final info = await plugin.androidInfo;
        brand = info.brand;
        model = info.model;
      } else if (Platform.isIOS) {
        final info = await plugin.iosInfo;
        brand = 'Apple';
        model =
            info.utsname.machine.isNotEmpty ? info.utsname.machine : info.model;
      }
    } catch (_) {
      // Keep the diagnostic useful even if platform metadata is unavailable.
    }

    final views = PlatformDispatcher.instance.views;
    final view = views.isEmpty ? null : views.first;
    final physicalSize = view?.physicalSize;
    final density = view?.devicePixelRatio;
    return ErrorDeviceMetadata(
      os:
          Platform.isIOS
              ? 'ios'
              : Platform.isAndroid
              ? 'android'
              : Platform.operatingSystem,
      osVersion: Platform.operatingSystemVersion,
      brand: brand,
      model: model,
      screenWidth: physicalSize?.width.round(),
      screenHeight: physicalSize?.height.round(),
      density: density,
      logicalResolution:
          physicalSize == null || density == null || density == 0
              ? null
              : '${(physicalSize.width / density).round()}x${(physicalSize.height / density).round()}',
    );
  }

  static String _safeErrorCode(String value) {
    final normalized = value.trim();
    return RegExp(r'^[A-Za-z_][A-Za-z0-9_.<>]*$').hasMatch(normalized)
        ? normalized
        : 'unknown_error';
  }

  /// Keeps only statically shaped stack frames. Arbitrary stack text can
  /// contain a request/response dump, a local path, or user-entered data.
  static String _safeStackTrace(StackTrace stackTrace) {
    final frames = <String>[];
    final packageFrame = RegExp(
      r'^\s*#(\d+)\s+([A-Za-z_$][A-Za-z0-9_.$<>]*)\s+\(((?:package|dart):[A-Za-z0-9_./-]+):(\d+):(\d+)\)\s*$',
    );
    final localFrame = RegExp(
      r'^\s*#(\d+)\s+([A-Za-z_$][A-Za-z0-9_.$<>]*)\s+\(file:[^)]+\)\s*$',
    );
    for (final rawLine in stackTrace.toString().split('\n')) {
      final packageMatch = packageFrame.firstMatch(rawLine);
      if (packageMatch != null) {
        frames.add(
          '#${packageMatch.group(1)} ${packageMatch.group(2)} '
          '(${packageMatch.group(3)}:${packageMatch.group(4)}:${packageMatch.group(5)})',
        );
      } else if (localFrame.firstMatch(rawLine) case final match?) {
        // Preserve the frame identity but never expose the device file path.
        frames.add('#${match.group(1)} ${match.group(2)} (<local>)');
      }
      if (frames.length >= 30) break;
    }
    if (frames.isEmpty) return '<stack trace unavailable>';
    return frames.join('\n');
  }

  static String _sanitizeDeviceValue(
    String value, {
    required int maximumLength,
  }) {
    var result =
        value
            .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
            .replaceAllMapped(
              RegExp(
                r'(password|pwd|token|authorization|cookie|residentIdCard|mobile|phone|content|text|body)\s*[:=]\s*[^\s,}&]+',
                caseSensitive: false,
              ),
              (match) => '${match.group(1)}=<redacted>',
            )
            .replaceAll(RegExp(r'(?<!\w)/(?:[^\s/]+/)+[^\s:]+'), '<path>')
            .replaceAll(
              RegExp(r'\b[A-Za-z]:\\(?:[^\\\s]+\\)*[^\\\s]+'),
              '<path>',
            )
            .trim();
    if (result.length > maximumLength) {
      result = result.substring(0, maximumLength);
    }
    return result;
  }
}

class ErrorDeviceMetadata {
  const ErrorDeviceMetadata({
    required this.os,
    required this.osVersion,
    required this.brand,
    required this.model,
    this.screenWidth,
    this.screenHeight,
    this.density,
    this.logicalResolution,
  });

  final String os;
  final String osVersion;
  final String brand;
  final String model;
  final int? screenWidth;
  final int? screenHeight;
  final double? density;
  final String? logicalResolution;

  Map<String, Object> toJson() => {
    'os': ClientErrorReporter._sanitizeDeviceValue(os, maximumLength: 64),
    'osVersion': ClientErrorReporter._sanitizeDeviceValue(
      osVersion,
      maximumLength: 128,
    ),
    'brand': ClientErrorReporter._sanitizeDeviceValue(brand, maximumLength: 64),
    'model': ClientErrorReporter._sanitizeDeviceValue(
      model,
      maximumLength: 128,
    ),
    'screen': {
      if (screenWidth != null) 'width': screenWidth!,
      if (screenHeight != null) 'height': screenHeight!,
      if (density != null) 'density': density!,
      if (logicalResolution != null) 'logicalResolution': logicalResolution!,
    },
  };
}
