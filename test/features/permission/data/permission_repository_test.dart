import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/client_risk_metadata.dart';
import 'package:omao_app/features/permission/data/permission_repository_impl.dart';
import 'package:omao_app/features/permission/domain/models/permission_code.dart';

import '../../../support/recording_http_adapter.dart';

void main() {
  group('permission.repository.activate-permission', () {
    test('posts-voucher-code-and-optional-device-serial-number', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final repository = PermissionRepositoryImpl(_client(adapter));

      await repository.activatePermission(
        ' CODE-123 ',
        deviceSerialNumber: 'SN-9',
      );

      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/voucherList/deductByCode');
      expect(request.data, {
        'voucherCode': ' CODE-123 ',
        'deviceSerialNumber': 'SN-9',
      });
      expect(request.extra[clientRiskMetadataExtraKey], isTrue);
    });

    test('omits-empty-device-serial-number', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final repository = PermissionRepositoryImpl(_client(adapter));

      await repository.activatePermission('CODE-123', deviceSerialNumber: '');

      expect(adapter.requests.single.data, {'voucherCode': 'CODE-123'});
    });

    test('throws-server-message-when-redemption-is-rejected', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({'code': 400, 'message': '兑换码无效'}),
      );
      final repository = PermissionRepositoryImpl(_client(adapter));

      expect(
        () => repository.activatePermission('BAD-CODE'),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('兑换码无效'),
          ),
        ),
      );
    });
  });

  group('permission.repository.catalog-and-device-binding', () {
    test('permission.catalog.maps-feature-access', () async {
      final repository = PermissionRepositoryImpl(
        _client(
          RecordingHttpAdapter(
            (_) => _jsonResponse({
              'code': 200,
              'data': [
                {'code': 'story', 'isGranted': true},
                {'code': 'export', 'isGranted': false},
              ],
            }),
          ),
        ),
      );

      final permissions = await repository.getPermissions();

      expect(permissions, hasLength(2));
      expect(await repository.checkPermission('story'), isTrue);
      expect(await repository.checkPermission('export'), isFalse);
      expect(await repository.checkPermission('missing'), isFalse);
    });

    test('permission.repository.error-and-malformed-data', () async {
      final networkFailure = PermissionRepositoryImpl(
        _client(
          RecordingHttpAdapter(
            (_) =>
                throw DioException(
                  requestOptions: RequestOptions(path: '/permissions'),
                  type: DioExceptionType.connectionError,
                ),
          ),
        ),
      );
      expect(await networkFailure.getPermissions(), isEmpty);

      final nonSuccess = PermissionRepositoryImpl(
        _client(RecordingHttpAdapter((_) => _jsonResponse({'code': 500}))),
      );
      expect(await nonSuccess.getPermissions(), isEmpty);

      final malformed = PermissionRepositoryImpl(
        _client(
          RecordingHttpAdapter(
            (_) => _jsonResponse({
              'code': 200,
              'data': [
                null,
                {'code': '', 'isGranted': true},
                {'code': 'story', 'isGranted': true},
                {'code': 'story', 'isGranted': false},
                {'code': 'export', 'isGranted': false},
                {'code': 'missing-grant'},
              ],
            }),
          ),
        ),
      );

      expect(await malformed.getPermissions(), [
        const PermissionCode(code: 'story', isGranted: false),
        const PermissionCode(code: 'export', isGranted: false),
      ]);
      expect(await malformed.checkPermission('story'), isFalse);
    });

    test('permission.activation-and-bind-device.contract', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));
      final repository = PermissionRepositoryImpl(_client(adapter));

      await repository.bindDevice('SN-9', omaoId: 'omao-1');

      expect(adapter.requests.single.path, '/userDevices');
      expect(adapter.requests.single.data, {
        'deviceSn': 'SN-9',
        'omaoId': 'omao-1',
      });
      expect(adapter.requests.single.extra[clientRiskMetadataExtraKey], isTrue);
    });
  });
}

ApiClient _client(RecordingHttpAdapter adapter) {
  final dio = Dio(BaseOptions(responseType: ResponseType.json))
    ..httpClientAdapter = adapter;
  return ApiClient(dio);
}

ResponseBody _jsonResponse(Map<String, dynamic> body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}
