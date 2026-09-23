import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../domain/models/permission_code.dart';
import '../domain/repositories/permission_repository.dart';

class PermissionRepositoryImpl implements PermissionRepository {
  final ApiClient _apiClient;

  PermissionRepositoryImpl(this._apiClient);

  @override
  Future<List<PermissionCode>> getPermissions() async {
    try {
      final json = await _apiClient.get(ApiEndpoints.permissions);
      final data = json['data'];
      if (json['code'] != 200 || data is! List) return const [];

      final byCode = <String, PermissionCode>{};
      for (final item in data) {
        final permission = _parsePermission(item);
        if (permission == null) continue;

        final existing = byCode[permission.code];
        // A conflicting duplicate must not accidentally grant access. Keep the
        // first metadata value and let a denied copy win deterministically.
        byCode[permission.code] =
            existing == null
                ? permission
                : existing.copyWith(
                  isGranted: existing.isGranted && permission.isGranted,
                );
      }
      return byCode.values.toList(growable: false);
    } catch (error) {
      // Permission discovery is a safe-deny boundary: callers receive an
      // empty catalog and therefore cannot enable a protected feature.
      debugPrint('[Permission] getPermissions failed: $error');
      return const [];
    }
  }

  PermissionCode? _parsePermission(Object? item) {
    if (item is! Map) return null;
    try {
      final json = Map<String, dynamic>.from(item);
      final code = json['code'];
      if (code is! String ||
          code.trim().isEmpty ||
          json['isGranted'] is! bool) {
        return null;
      }
      json['code'] = code.trim();
      return PermissionCode.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> checkPermission(String code) async {
    final permissions = await getPermissions();
    return permissions.any((p) => p.code == code && p.isGranted);
  }

  @override
  Future<void> activatePermission(
    String code, {
    String? deviceSerialNumber,
  }) async {
    final data = <String, dynamic>{'voucherCode': code};
    if (deviceSerialNumber != null && deviceSerialNumber.isNotEmpty) {
      data['deviceSerialNumber'] = deviceSerialNumber;
    }

    final json = await _apiClient.post(
      ApiEndpoints.redeemCode,
      data: data,
      options: ApiClient.withClientRiskMetadata(null),
    );
    final respCode = json['code'] as int?;
    if (respCode != 200) {
      final message = json['message'] as String? ?? '激活失败';
      throw Exception(message);
    }
  }

  @override
  Future<void> bindDevice(String deviceSn, {required String omaoId}) async {
    debugPrint(
      '[BindDevice] POST ${ApiEndpoints.userDevices} '
      'body: {deviceSn: $deviceSn, omaoId: $omaoId}',
    );
    try {
      final json = await _apiClient.post(
        ApiEndpoints.userDevices,
        data: {'deviceSn': deviceSn, 'omaoId': omaoId},
        options: ApiClient.withClientRiskMetadata(null),
      );
      debugPrint('[BindDevice] response: $json');
      final respCode = json['code'] as int?;
      if (respCode != 200 && respCode != 0) {
        final message = json['message'] as String? ?? '设备验证失败';
        throw Exception(message);
      }
    } catch (e) {
      debugPrint('[BindDevice] error: ${e.runtimeType}: $e');
      rethrow;
    }
  }
}
