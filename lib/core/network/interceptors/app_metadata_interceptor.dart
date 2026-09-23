import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';

import '../client_risk_metadata.dart';

/// Adds app and device metadata to every API request.
///
/// Values are cached after the first request because they do not change during
/// a process lifetime.
class AppMetadataInterceptor extends Interceptor {
  static const _unknown = 'unknown';
  static const _defaultCollectionTimeout = Duration(milliseconds: 300);

  AppMetadataInterceptor({
    Future<PackageInfo> Function()? packageInfo,
    String Function()? platform,
    Future<AppDeviceMetadata> Function()? deviceMetadata,
    Future<ClientRiskMetadata> Function()? clientRiskMetadata,
    String Function()? requestId,
    Duration collectionTimeout = _defaultCollectionTimeout,
  }) : _packageInfo = packageInfo ?? PackageInfo.fromPlatform,
       _platform = platform ?? _resolvePlatform,
       _deviceMetadata = deviceMetadata ?? _resolveDeviceMetadata,
       _clientRiskMetadata =
           clientRiskMetadata ?? ClientRiskMetadataCollector().collect,
       _requestId = requestId ?? _newRequestId,
       _collectionTimeout = collectionTimeout;

  final Future<PackageInfo> Function() _packageInfo;
  final String Function() _platform;
  final Future<AppDeviceMetadata> Function() _deviceMetadata;
  final Future<ClientRiskMetadata> Function() _clientRiskMetadata;
  final String Function() _requestId;
  final Duration _collectionTimeout;
  Future<PackageInfo>? _cachedPackageInfo;
  Future<AppDeviceMetadata>? _cachedDeviceMetadata;
  Future<ClientRiskMetadata>? _cachedClientRiskMetadata;

  static String _newRequestId() => const Uuid().v4();

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final values = await Future.wait<Object>([
      _cachedPackageInfo ??= _loadPackageInfo(),
      _cachedDeviceMetadata ??= _loadDeviceMetadata(),
    ]);
    final info = values[0] as PackageInfo;
    final device = values[1] as AppDeviceMetadata;

    options.headers['X-Device-Brand'] = _headerValue(
      device.brand,
      maxLength: 64,
    );
    options.headers['X-Device-Model'] = _headerValue(
      device.model,
      maxLength: 128,
    );
    options.headers['X-Device-Os'] = _enumHeaderValue(
      device.os,
      allowed: const {'android', 'ios'},
    );
    options.headers['X-Device-Type'] = _enumHeaderValue(
      device.type,
      allowed: const {'mobile', 'desktop'},
    );
    options.headers['X-App-Version'] = _headerValue(
      info.version,
      maxLength: 64,
    );
    options.headers['X-App-Build'] = _headerValue(
      info.buildNumber,
      maxLength: 64,
    );
    options.headers.putIfAbsent('X-Request-Id', _requestId);
    if (options.extra[clientRiskMetadataExtraKey] == true) {
      final metadata =
          await (_cachedClientRiskMetadata ??= _loadClientRiskMetadata());
      final value = metadata.toHeaderValue();
      if (value != null) options.headers['X-Client-Ext'] = value;
    }
    // Kept for compatibility with existing backend behavior.
    options.headers['X-Platform'] = _platform();
    handler.next(options);
  }

  Future<PackageInfo> _loadPackageInfo() async {
    try {
      return await _packageInfo().timeout(_collectionTimeout);
    } catch (_) {
      return PackageInfo(
        appName: '',
        packageName: '',
        version: _unknown,
        buildNumber: _unknown,
        buildSignature: '',
      );
    }
  }

  Future<AppDeviceMetadata> _loadDeviceMetadata() async {
    try {
      return await _deviceMetadata().timeout(_collectionTimeout);
    } catch (_) {
      return AppDeviceMetadata(
        brand: _unknown,
        model: _unknown,
        os: _resolvePlatform(),
        type: _resolveDeviceType(),
      );
    }
  }

  Future<ClientRiskMetadata> _loadClientRiskMetadata() async {
    try {
      return await _clientRiskMetadata().timeout(_collectionTimeout);
    } catch (_) {
      return const ClientRiskMetadata();
    }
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

  static Future<AppDeviceMetadata> _resolveDeviceMetadata() async {
    try {
      final deviceInfo = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final info = await deviceInfo.androidInfo;
        return AppDeviceMetadata(
          brand: info.brand,
          model: info.model,
          os: 'android',
          type: 'mobile',
        );
      }
      if (Platform.isIOS) {
        final info = await deviceInfo.iosInfo;
        return AppDeviceMetadata(
          brand: 'Apple',
          model:
              info.utsname.machine.isNotEmpty
                  ? info.utsname.machine
                  : info.model,
          os: 'ios',
          type: 'mobile',
        );
      }
    } catch (_) {
      // Device-info collection must never block a business request.
    }

    return AppDeviceMetadata(
      brand: 'unknown',
      model: 'unknown',
      os: _resolvePlatform(),
      type: _resolveDeviceType(),
    );
  }

  static String _resolveDeviceType() {
    if (Platform.isAndroid || Platform.isIOS) {
      return 'mobile';
    }
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      return 'desktop';
    }
    return 'unknown';
  }

  static String _enumHeaderValue(String value, {required Set<String> allowed}) {
    final normalized = _headerValue(value, maxLength: 64).toLowerCase();
    return allowed.contains(normalized) ? normalized : _unknown;
  }

  /// Normalizes untrusted platform metadata into a single-line header value.
  static String _headerValue(String value, {required int maxLength}) {
    final buffer = StringBuffer();
    var length = 0;
    for (final rune in value.trim().runes) {
      // HTTP header values must not contain control characters, particularly
      // CR/LF, which could otherwise make logs and downstream parsers unsafe.
      if (rune < 0x20 || rune == 0x7f) continue;
      if (length >= maxLength) break;
      buffer.writeCharCode(rune);
      length++;
    }
    final normalized = buffer.toString().trim();
    return normalized.isEmpty ? _unknown : normalized;
  }
}

class AppDeviceMetadata {
  const AppDeviceMetadata({
    required this.brand,
    required this.model,
    required this.os,
    required this.type,
  });

  final String brand;
  final String model;
  final String os;
  final String type;
}
