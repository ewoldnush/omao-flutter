import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../domain/models/device_history_record.dart';
import '../domain/repositories/device_history_repository.dart';

class DeviceHistoryProtocolException implements Exception {
  const DeviceHistoryProtocolException(this.message);

  final String message;

  @override
  String toString() => 'DeviceHistoryProtocolException: $message';
}

class DeviceHistoryRepositoryImpl implements DeviceHistoryRepository {
  DeviceHistoryRepositoryImpl(this._apiClient);

  final ApiClient _apiClient;

  @override
  Future<List<DeviceHistoryRecord>> fetchMyDevices() async {
    try {
      final json = await _apiClient.get(ApiEndpoints.userDevicesMe);
      final code = json['code'];
      final numericCode =
          code is int ? code : int.tryParse('${code ?? ''}'.trim());
      if (numericCode != 200 && numericCode != 0) {
        final msg = json['message'] ?? json['msg'] ?? '查询设备历史失败';
        throw Exception(msg);
      }
      final data = json['data'];
      if (data is! List) {
        throw const DeviceHistoryProtocolException(
          'Successful history response must contain a list',
        );
      }
      return List<DeviceHistoryRecord>.unmodifiable(data.map(_parseRecord));
    } catch (e, st) {
      debugPrint('[DeviceHistory] fetchMyDevices failed: $e\n$st');
      rethrow;
    }
  }

  @override
  Future<bool> hasEverConnected() async {
    final list = await fetchMyDevices();
    if (list.isEmpty) return false;
    return list.any((record) => record.hasEverConnected);
  }

  @override
  Future<void> recordConnection({
    required String deviceSn,
    String? logicalDeviceId,
    String? platformDeviceId,
    String? deviceModel,
    String? brand,
  }) async {
    final sn = deviceSn.trim();
    if (sn.isEmpty) {
      debugPrint('[DeviceHistory] recordConnection skipped: empty sn');
      return;
    }
    try {
      final body = <String, dynamic>{
        'deviceSn': sn,
        if (deviceModel != null && deviceModel.trim().isNotEmpty)
          'deviceModel': deviceModel.trim(),
        if (brand != null && brand.trim().isNotEmpty) 'brand': brand.trim(),
        if (logicalDeviceId != null && logicalDeviceId.trim().isNotEmpty)
          'logicalDeviceId': logicalDeviceId.trim(),
        if (platformDeviceId != null && platformDeviceId.trim().isNotEmpty)
          'platformDeviceId': platformDeviceId.trim(),
      };
      final connectionEventId = const Uuid().v4();
      final options = Options(headers: {'Idempotency-Key': connectionEventId});
      var json = await _apiClient.post(
        ApiEndpoints.userDevices,
        data: Map<String, dynamic>.from(body),
        options: options,
      );
      if (_mayRetryWithoutUnsupportedIdentityFields(json, body)) {
        final unsupported = List<String>.from(
          json['unsupportedFields'] as List,
        );
        for (final field in unsupported) {
          body.remove(field);
        }
        json = await _apiClient.post(
          ApiEndpoints.userDevices,
          data: Map<String, dynamic>.from(body),
          options: options,
        );
      }
      if (!_isSuccess(json)) {
        final code = json['code'];
        debugPrint(
          '[DeviceHistory] recordConnection failed code=$code '
          'msg=${json['message'] ?? json['msg']}',
        );
        return;
      }
      debugPrint(
        '[DeviceHistory] recorded connection deviceSn=$sn '
        'model=${deviceModel ?? ""} brand=${brand ?? ""}',
      );
    } catch (e, st) {
      debugPrint('[DeviceHistory] recordConnection error: $e\n$st');
    }
  }

  static bool _isSuccess(Map<String, dynamic> json) {
    final code = json['code'];
    final numericCode =
        code is int ? code : int.tryParse('${code ?? ''}'.trim());
    return numericCode == 200 || numericCode == 0;
  }

  static bool _mayRetryWithoutUnsupportedIdentityFields(
    Map<String, dynamic> json,
    Map<String, dynamic> body,
  ) {
    if (json['code'] != 'unsupported_request_fields' ||
        json['requestApplied'] != false) {
      return false;
    }
    final unsupported = json['unsupportedFields'];
    if (unsupported is! List || unsupported.isEmpty) return false;
    const allowed = {'logicalDeviceId', 'platformDeviceId'};
    return unsupported.every(
      (field) =>
          field is String && allowed.contains(field) && body.containsKey(field),
    );
  }

  static DeviceHistoryRecord _parseRecord(Object? raw) {
    if (raw is! Map) {
      throw const DeviceHistoryProtocolException(
        'History item must be an object',
      );
    }
    final json = Map<String, dynamic>.from(raw);
    final id = _requiredPositiveInt(json, const ['id']);
    final deviceSn = _requiredString(json, const ['deviceSn', 'device_sn']);
    _validateOptionalNonNegativeInt(json, const [
      'connectionCount',
      'connection_count',
    ]);
    _validateOptionalDate(json, const [
      'firstConnectionAt',
      'first_connection_at',
    ]);
    _validateOptionalDate(json, const [
      'lastConnectionAt',
      'last_connection_at',
    ]);
    final record = DeviceHistoryRecord.fromJson(json);
    if (record.id != id || record.deviceSn != deviceSn) {
      throw const DeviceHistoryProtocolException(
        'History item has invalid identity',
      );
    }
    return record;
  }

  static int _requiredPositiveInt(
    Map<String, dynamic> json,
    List<String> keys,
  ) {
    final value = _presentValue(json, keys);
    final parsed =
        value is int
            ? value
            : value is String
            ? int.tryParse(value.trim())
            : null;
    if (parsed == null || parsed <= 0) {
      throw const DeviceHistoryProtocolException('History item has invalid id');
    }
    return parsed;
  }

  static String _requiredString(Map<String, dynamic> json, List<String> keys) {
    final value = _presentValue(json, keys);
    if (value is! String || value.trim().isEmpty) {
      throw const DeviceHistoryProtocolException(
        'History item has invalid deviceSn',
      );
    }
    return value.trim();
  }

  static void _validateOptionalNonNegativeInt(
    Map<String, dynamic> json,
    List<String> keys,
  ) {
    if (!_containsAny(json, keys)) return;
    final value = _presentValue(json, keys);
    final parsed =
        value is int
            ? value
            : value is String
            ? int.tryParse(value.trim())
            : null;
    if (parsed == null || parsed < 0) {
      throw const DeviceHistoryProtocolException(
        'History item has invalid connectionCount',
      );
    }
  }

  static void _validateOptionalDate(
    Map<String, dynamic> json,
    List<String> keys,
  ) {
    if (!_containsAny(json, keys)) return;
    final value = _presentValue(json, keys);
    if (value is! String ||
        DateTime.tryParse(value.replaceFirst(' ', 'T')) == null) {
      throw const DeviceHistoryProtocolException(
        'History item has invalid timestamp',
      );
    }
  }

  static Object? _presentValue(
    Map<String, dynamic> json,
    List<String> keys, {
    bool required = true,
  }) {
    for (final key in keys) {
      if (json.containsKey(key)) return json[key];
    }
    if (required) {
      throw const DeviceHistoryProtocolException(
        'History item is missing a required field',
      );
    }
    return null;
  }

  static bool _containsAny(Map<String, dynamic> json, List<String> keys) =>
      keys.any(json.containsKey);
}
