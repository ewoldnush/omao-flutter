import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

const clientRiskMetadataExtraKey = 'omao.includeClientRiskMetadata';

class ClientRiskMetadata {
  const ClientRiskMetadata({
    this.manufacturerOs,
    this.manufacturerOsVersion,
    this.marketModel,
  });

  final String? manufacturerOs;
  final String? manufacturerOsVersion;
  final String? marketModel;

  String? toHeaderValue() {
    final body = <String, dynamic>{
      'v': 1,
      if (_value(manufacturerOs, 64) case final value?) 'mfr_os': value,
      if (_value(manufacturerOsVersion, 128) case final value?)
        'mfr_os_version': value,
      if (_value(marketModel, 128) case final value?) 'market_model': value,
    };
    if (body.length == 1) return null;

    final encoded = base64Url
        .encode(utf8.encode(jsonEncode(body)))
        .replaceAll('=', '');
    return encoded.length <= 2048 ? encoded : null;
  }

  static String? _value(String? value, int maximumLength) {
    if (value == null) return null;
    final buffer = StringBuffer();
    var length = 0;
    for (final rune in value.trim().runes) {
      if (rune < 0x20 || rune == 0x7f) continue;
      if (length >= maximumLength) break;
      buffer.writeCharCode(rune);
      length++;
    }
    final normalized = buffer.toString().trim();
    return normalized.isEmpty ? null : normalized;
  }
}

class ClientRiskMetadataCollector {
  static const _defaultCollectionTimeout = Duration(milliseconds: 300);

  ClientRiskMetadataCollector({
    Future<Map<Object?, Object?>?> Function()? androidMetadata,
    bool Function()? isAndroid,
    Duration collectionTimeout = _defaultCollectionTimeout,
  }) : _androidMetadata = androidMetadata ?? _loadAndroidMetadata,
       _isAndroid = isAndroid ?? _defaultIsAndroid,
       _collectionTimeout = collectionTimeout;

  static const _channel = MethodChannel('com.omao/risk_device_metadata');

  final Future<Map<Object?, Object?>?> Function() _androidMetadata;
  final bool Function() _isAndroid;
  final Duration _collectionTimeout;

  Future<ClientRiskMetadata> collect() async {
    if (!_isAndroid()) return const ClientRiskMetadata();
    try {
      final values = await _androidMetadata().timeout(_collectionTimeout);
      return ClientRiskMetadata(
        manufacturerOs: _string(values?['mfrOs']),
        manufacturerOsVersion: _string(values?['mfrOsVersion']),
        marketModel: _string(values?['marketModel']),
      );
    } catch (_) {
      return const ClientRiskMetadata();
    }
  }

  static Future<Map<Object?, Object?>?> _loadAndroidMetadata() =>
      _channel.invokeMapMethod<Object?, Object?>('getRiskDeviceMetadata');

  static bool _defaultIsAndroid() => Platform.isAndroid;

  static String? _string(Object? value) => value is String ? value : null;
}
