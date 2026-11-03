import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../domain/models/device_history_record.dart';
import '../domain/repositories/device_history_repository.dart';

class DeviceHistoryRepositoryImpl implements DeviceHistoryRepository {
  DeviceHistoryRepositoryImpl(this._apiClient);

  final ApiClient _apiClient;

  /// 后端 Jackson 只接受这个格式的 LocalDateTime。与 story_repository_impl
  /// 里 `_backendDateTimeFormat` 同一约定。
  static final DateFormat _backendDateTimeFormat = DateFormat(
    'yyyy-MM-dd HH:mm:ss',
  );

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
      if (data is! List) return const [];
      return data
          .whereType<Map>()
          .map(
            (e) => DeviceHistoryRecord.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList(growable: false);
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
      final now = _backendDateTimeFormat.format(DateTime.now());
      final body = <String, dynamic>{
        'deviceSn': sn,
        'firstConnectionAt': now,
        'lastConnectionAt': now,
        'connectionCount': 1,
        if (deviceModel != null && deviceModel.trim().isNotEmpty)
          'deviceModel': deviceModel.trim(),
        if (brand != null && brand.trim().isNotEmpty) 'brand': brand.trim(),
        if (logicalDeviceId != null && logicalDeviceId.trim().isNotEmpty)
          'logicalDeviceId': logicalDeviceId.trim(),
        if (platformDeviceId != null && platformDeviceId.trim().isNotEmpty)
          'platformDeviceId': platformDeviceId.trim(),
      };
      final hasExtendedIdentity =
          body.containsKey('logicalDeviceId') ||
          body.containsKey('platformDeviceId');
      Map<String, dynamic> json;
      try {
        json = await _apiClient.post(
          ApiEndpoints.userDevices,
          data: Map<String, dynamic>.from(body),
        );
      } on DioException catch (error) {
        final statusCode = error.response?.statusCode;
        if (!hasExtendedIdentity ||
            statusCode == null ||
            statusCode < 400 ||
            statusCode >= 500) {
          rethrow;
        }
        // Strict older servers can reject unknown JSON fields at HTTP level.
        // Retry the exact historical request shape in that case as well.
        body
          ..remove('logicalDeviceId')
          ..remove('platformDeviceId');
        json = await _apiClient.post(
          ApiEndpoints.userDevices,
          data: Map<String, dynamic>.from(body),
        );
      }
      if (!_isSuccess(json) && hasExtendedIdentity) {
        // Older deployments can reject unknown JSON fields. Retry the exact
        // historical request shape so the additive identity metadata never
        // prevents the pre-existing device-history behavior.
        body
          ..remove('logicalDeviceId')
          ..remove('platformDeviceId');
        json = await _apiClient.post(
          ApiEndpoints.userDevices,
          data: Map<String, dynamic>.from(body),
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
}
