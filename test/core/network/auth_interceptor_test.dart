import 'dart:async';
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

    test('preserves-captured-credentials-over-current-storage', () async {
      SharedPreferences.setMockInitialValues({'auth_token': 'token-b'});
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio = _dio(adapter);

      await dio.post(
        '/account/security-operation',
        options: AuthInterceptor.withCapturedCredentials(
          const TokenClearTarget(userId: 'user-a', token: 'token-a'),
        ),
      );

      final headers = adapter.requests.single.headers;
      expect(headers['satoken'], 'token-a');
      expect(headers['Cookie'], 'satoken=token-a');
    });

    test('public-recovery-request-does-not-inherit-current-token', () async {
      SharedPreferences.setMockInitialValues({'auth_token': 'token-b'});
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio = _dio(adapter);

      await dio.post(
        '/auth/resetPassword',
        options: AuthInterceptor.withoutCredentials(),
      );

      final headers = adapter.requests.single.headers;
      expect(headers.containsKey('satoken'), isFalse);
      expect(headers.containsKey('Cookie'), isFalse);
    });

    test('public-recovery-request-removes-explicit-auth-headers', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio = _dio(adapter);

      await dio.post(
        '/auth/resetPassword',
        options: AuthInterceptor.withoutCredentials(
          base: Options(
            headers: {
              'SATOKEN': 'token-a',
              'cookie': 'satoken=token-a',
              'X-Request-Id': 'request-1',
            },
          ),
        ),
      );

      final headers = adapter.requests.single.headers;
      final headerNames = headers.keys.map((name) => name.toLowerCase());
      expect(headerNames, isNot(contains('satoken')));
      expect(headerNames, isNot(contains('cookie')));
      expect(headers['X-Request-Id'], 'request-1');
    });

    test(
      'force-logout-on-401.triggers-once-and-defers-token-cleanup',
      () async {
        SharedPreferences.setMockInitialValues({'auth_token': 'token-123'});
        var logoutCount = 0;
        final adapter = RecordingHttpAdapter(
          (_) => _jsonResponse({'code': 1020}),
        );
        final dio = _dio(adapter, onForceLogout: (_) => logoutCount++);

        await Future.wait([dio.get('/messages'), dio.get('/profile')]);
        await Future<void>.delayed(Duration.zero);

        expect(logoutCount, 1);
        expect(await TokenStorage().getToken(), 'token-123');
      },
    );

    test('skips-auth-paths', () async {
      SharedPreferences.setMockInitialValues({'auth_token': 'token-123'});
      var logoutCount = 0;
      final adapter = RecordingHttpAdapter((request) {
        return _jsonResponse({'code': 401}, statusCode: 200);
      });
      final dio = _dio(adapter, onForceLogout: (_) => logoutCount++);

      await dio.post('/auth/login');
      await Future<void>.delayed(Duration.zero);
      expect(logoutCount, 0);
      expect(await TokenStorage().getToken(), 'token-123');

      await dio.get('/auth/getCurrentUserInfo');
      await Future<void>.delayed(Duration.zero);
      expect(logoutCount, 1);
      expect(await TokenStorage().getToken(), 'token-123');
    });

    test('late-old-session-401-does-not-clear-new-session-token', () async {
      SharedPreferences.setMockInitialValues({'auth_token': 'token-old'});
      var sessionGeneration = 1;
      var logoutCount = 0;
      final firstResponse = Completer<ResponseBody>();
      var requestCount = 0;
      final adapter = RecordingHttpAdapter((_) {
        requestCount++;
        if (requestCount == 1) return firstResponse.future;
        return _jsonResponse({'code': 1020});
      });
      final dio = _dio(
        adapter,
        currentSessionGeneration: () => sessionGeneration,
        onForceLogout: (_) => logoutCount++,
      );

      final oldRequest = dio.get('/messages');
      await _waitFor(() => adapter.requests.isNotEmpty);
      sessionGeneration = 2;
      await TokenStorage().saveToken('token-new');
      firstResponse.complete(_jsonResponse({'code': 1020}));
      await oldRequest;
      await Future<void>.delayed(Duration.zero);

      expect(logoutCount, 0);
      expect(await TokenStorage().getToken(), 'token-new');

      await dio.get('/messages');
      await Future<void>.delayed(Duration.zero);

      expect(logoutCount, 1);
      expect(await TokenStorage().getToken(), 'token-new');
    });

    test(
      'late-old-session-http-401-does-not-clear-new-session-token',
      () async {
        SharedPreferences.setMockInitialValues({'auth_token': 'token-old'});
        var sessionGeneration = 1;
        var logoutCount = 0;
        final firstResponse = Completer<ResponseBody>();
        final adapter = RecordingHttpAdapter((_) => firstResponse.future);
        final dio = _dio(
          adapter,
          currentSessionGeneration: () => sessionGeneration,
          onForceLogout: (_) => logoutCount++,
        );

        final oldRequest = dio.get('/messages');
        await _waitFor(() => adapter.requests.isNotEmpty);
        sessionGeneration = 2;
        await TokenStorage().saveToken('token-new');
        firstResponse.complete(_jsonResponse({'code': 401}, statusCode: 401));
        await expectLater(oldRequest, throwsA(isA<DioException>()));
        await Future<void>.delayed(Duration.zero);

        expect(logoutCount, 0);
        expect(await TokenStorage().getToken(), 'token-new');
      },
    );

    test(
      'new-session-can-force-logout-after-an-earlier-force-logout',
      () async {
        SharedPreferences.setMockInitialValues({'auth_token': 'token-old'});
        var sessionGeneration = 1;
        final forceLogoutGenerations = <int>[];
        final dio = _dio(
          RecordingHttpAdapter((_) => _jsonResponse({'code': 1020})),
          currentSessionGeneration: () => sessionGeneration,
          onForceLogout: forceLogoutGenerations.add,
        );
        final interceptor =
            dio.interceptors.whereType<AuthInterceptor>().single;

        await dio.get('/messages');
        await Future<void>.delayed(Duration.zero);
        sessionGeneration = 2;
        interceptor.beginSession(sessionGeneration);
        await TokenStorage().saveToken('token-new');
        await dio.get('/messages');
        await Future<void>.delayed(Duration.zero);

        expect(forceLogoutGenerations, [1, 2]);
        expect(await TokenStorage().getToken(), 'token-new');
      },
    );
  });
}

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('等待请求发出超时');
}

Dio _dio(
  RecordingHttpAdapter adapter, {
  void Function(int sessionGeneration)? onForceLogout,
  int? Function()? currentSessionGeneration,
}) {
  return Dio(BaseOptions(responseType: ResponseType.json))
    ..httpClientAdapter = adapter
    ..interceptors.add(
      AuthInterceptor(
        TokenStorage(),
        currentSessionGeneration: currentSessionGeneration ?? () => 1,
        onForceLogout: onForceLogout,
      ),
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
