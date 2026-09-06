import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/permission/data/permission_repository_impl.dart';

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
