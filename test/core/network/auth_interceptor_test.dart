import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/interceptors/auth_interceptor.dart';
import 'package:omao_app/core/storage/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/recording_http_adapter.dart';

void main() {
  group('core.network.auth-interceptor', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('injects-token', () async {
      SharedPreferences.setMockInitialValues({'auth_token': 'token-123'});
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio = _dio(adapter);

      await dio.get('/messages');

      final headers = adapter.requests.single.headers;
      expect(headers['satoken'], 'token-123');
      expect(headers['Cookie'], 'satoken=token-123');
    });

    test('force-logout-on-401.triggers-once-and-clears-token', () async {
      SharedPreferences.setMockInitialValues({'auth_token': 'token-123'});
      var logoutCount = 0;
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({'code': 1020}),
      );
      final dio = _dio(adapter, onForceLogout: () => logoutCount++);

      await Future.wait([dio.get('/messages'), dio.get('/profile')]);
      await Future<void>.delayed(Duration.zero);

      expect(logoutCount, 1);
      expect(await TokenStorage().getToken(), isNull);
    });

    test('skips-auth-paths', () async {
      SharedPreferences.setMockInitialValues({'auth_token': 'token-123'});
      var logoutCount = 0;
      final adapter = RecordingHttpAdapter((request) {
        return _jsonResponse({'code': 401}, statusCode: 200);
      });
      final dio = _dio(adapter, onForceLogout: () => logoutCount++);

      await dio.post('/auth/login');
      await Future<void>.delayed(Duration.zero);
      expect(logoutCount, 0);
      expect(await TokenStorage().getToken(), 'token-123');

      await dio.get('/auth/getCurrentUserInfo');
      await Future<void>.delayed(Duration.zero);
      expect(logoutCount, 1);
      expect(await TokenStorage().getToken(), isNull);
    });
  });
}

Dio _dio(RecordingHttpAdapter adapter, {void Function()? onForceLogout}) {
  return Dio(BaseOptions(responseType: ResponseType.json))
    ..httpClientAdapter = adapter
    ..interceptors.add(
      AuthInterceptor(TokenStorage(), onForceLogout: onForceLogout),
    );
}

ResponseBody _jsonResponse(Map<String, dynamic> body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}
