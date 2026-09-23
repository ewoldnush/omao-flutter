import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/client_risk_metadata.dart';
import 'package:omao_app/core/network/interceptors/auth_interceptor.dart';
import 'package:omao_app/core/session/account_security_operation_scope.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/token_storage.dart';
import 'package:omao_app/features/auth/data/auth_repository_impl.dart';
import 'package:omao_app/features/auth/domain/models/auth_exception.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/recording_http_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('auth.repository', () {
    test('auth.login.code-request.sends-payload', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final repository = _repository(adapter);

      await repository.sendVerificationCode('13812345678');
      await repository.sendVerificationCode('13912345678', isRegister: true);

      expect(adapter.requests[0].path, '/auth/v2/sendLoginCode');
      expect(adapter.requests[0].data, {'mobile': '13812345678'});
      expect(adapter.requests[1].path, '/auth/v2/sendRegisterCode');
      expect(adapter.requests[1].data, {'mobile': '13912345678'});
      expect(
        adapter.requests.map(
          (request) => request.extra[clientRiskMetadataExtraKey],
        ),
        [true, true],
      );
    });

    test('auth.login.repository.persists-token-and-user-id', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {
            'userId': 'user-1',
            'token': 'token-1',
            'mobile': '13812345678',
          },
        }),
      );

      final user = await _repository(
        adapter,
      ).loginWithCode(phone: '13812345678', code: '123456');

      expect(user.id, 'user-1');
      expect(await TokenStorage().getToken(), 'token-1');
      expect(await TokenStorage().getCurrentUserId(), 'user-1');
      expect(adapter.requests.single.path, '/auth/v2/loginByCode');
      expect(adapter.requests.single.data, {
        'mobile': '13812345678',
        'code': '123456',
      });
      expect(adapter.requests.single.extra[clientRiskMetadataExtraKey], isTrue);
    });

    test('auth.register.success.requires-token-and-id', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {
            'userId': 'user-1',
            'token': 'token-1',
            'mobile': '13812345678',
          },
        }),
      );
      final repository = _repository(adapter);

      final user = await repository.register(
        phone: '13812345678',
        code: '123456',
        password: 'password-1',
      );

      expect(user.id, 'user-1');
      expect(await TokenStorage().getToken(), 'token-1');
      expect(await TokenStorage().getCurrentUserId(), 'user-1');
      expect(adapter.requests.single.data, {
        'mobile': '13812345678',
        'code': '123456',
        'password': 'password-1',
        'veryPassword': 'password-1',
      });
      expect(adapter.requests.single.extra[clientRiskMetadataExtraKey], isTrue);
    });

    test('auth.register.rejects-a-response-without-token-or-user-id', () async {
      final missingToken = _repository(
        RecordingHttpAdapter(
          (_) => _jsonResponse({
            'code': 200,
            'data': {'userId': 'user-1'},
          }),
        ),
      );
      await expectLater(
        missingToken.register(phone: '13812345678', code: '123456'),
        throwsA(isA<AuthException>()),
      );

      final missingId = _repository(
        RecordingHttpAdapter(
          (_) => _jsonResponse({
            'code': 200,
            'data': {'token': 'token-1'},
          }),
        ),
      );
      await expectLater(
        missingId.register(phone: '13812345678', code: '123456'),
        throwsA(isA<AuthException>()),
      );
    });

    test('auth.current-user.401-does-not-clear-global-credentials', () async {
      SharedPreferences.setMockInitialValues({
        'auth_token': 'token-1',
        'current_user_id': 'user-1',
      });
      final repository = _repository(
        RecordingHttpAdapter(
          (_) => _jsonResponse({'code': 401}, statusCode: 401),
        ),
      );

      expect(await repository.getCurrentUser(), isNull);
      expect(await TokenStorage().getToken(), 'token-1');
      expect(await TokenStorage().getCurrentUserId(), 'user-1');
    });

    test('auth.current-user.falls-back-to-minimal-local-user', () async {
      SharedPreferences.setMockInitialValues({
        'auth_token': 'token-1',
        'current_user_id': 'user-1',
      });
      final repository = _repository(
        RecordingHttpAdapter((_) => _jsonResponse({'code': 500})),
      );

      final user = await repository.getCurrentUser();

      expect(user?.id, 'user-1');
      expect(user?.phone, isEmpty);
      expect(user?.token, 'token-1');
    });

    test('auth.identity-verification.repository.maps-statuses', () async {
      final underage = await _repository(
        RecordingHttpAdapter(
          (_) => _jsonResponse({
            'code': 200,
            'data': {'isAdult': false},
          }),
        ),
      ).verifyIdentity(
        name: '小猫',
        idNumber: '123456789012345678',
        request: _capturedRequest(),
      );
      final verified = await _repository(
        RecordingHttpAdapter((_) => _jsonResponse({'code': 1008})),
      ).verifyIdentity(
        name: '小猫',
        idNumber: '123456789012345678',
        request: _capturedRequest(),
      );
      final failed = await _repository(
        RecordingHttpAdapter(
          (_) => _jsonResponse({'code': 1004, 'message': '身份不一致'}),
        ),
      ).verifyIdentity(
        name: '小猫',
        idNumber: '123456789012345678',
        request: _capturedRequest(),
      );

      expect(underage.status, VerificationStatus.underage);
      expect(verified.status, VerificationStatus.verified);
      expect(failed.status, VerificationStatus.failed);
      expect(failed.message, '身份不一致');
    });

    test(
      'auth.logout.repository.failure-does-not-mutate-local-token',
      () async {
        SharedPreferences.setMockInitialValues({
          'auth_token': 'token-1',
          'current_user_id': 'user-1',
        });
        final repository = _repository(
          RecordingHttpAdapter(
            (_) => _jsonResponse({'code': 500}, statusCode: 500),
          ),
        );

        await repository.logout();

        expect(await TokenStorage().getToken(), 'token-1');
        expect(await TokenStorage().getCurrentUserId(), 'user-1');
      },
    );

    test('auth.logout.repository-uses-captured-credentials', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final repository = _repository(adapter);

      await repository.logout(
        credentials: const TokenClearTarget(userId: 'user-a', token: 'token-a'),
      );

      final request = adapter.requests.single;
      expect(request.queryParameters, {'userId': 'user-a'});
      expect(request.headers['satoken'], 'token-a');
      expect(request.headers['Cookie'], 'satoken=token-a');
    });

    test(
      'auth.logout.interceptor-does-not-overwrite-captured-credentials',
      () async {
        SharedPreferences.setMockInitialValues({
          'auth_token': 'token-b',
          'current_user_id': 'user-b',
        });
        final adapter = RecordingHttpAdapter(
          (_) => _jsonResponse({'code': 200}),
        );
        final repository = _repository(adapter, withAuthInterceptor: true);

        await repository.logout(
          credentials: const TokenClearTarget(
            userId: 'user-a',
            token: 'token-a',
          ),
        );

        final request = adapter.requests.single;
        expect(request.queryParameters, {'userId': 'user-a'});
        expect(request.headers['satoken'], 'token-a');
        expect(request.headers['Cookie'], 'satoken=token-a');
      },
    );
  });
}

AuthRepositoryImpl _repository(
  RecordingHttpAdapter adapter, {
  bool withAuthInterceptor = false,
}) {
  final dio = Dio(BaseOptions(responseType: ResponseType.json))
    ..httpClientAdapter = adapter;
  if (withAuthInterceptor) {
    dio.interceptors.add(AuthInterceptor(TokenStorage()));
  }
  return AuthRepositoryImpl(ApiClient(dio), TokenStorage());
}

CapturedAuthRequest _capturedRequest() {
  final lifecycle = SessionLifecycle()..beginSession('test-user');
  return AccountSecurityOperationScope(
    type: AccountSecurityOperationType.identityUpdate,
    lease: lifecycle.requireActiveLease(),
    credentials: const TokenClearTarget(
      userId: 'test-user',
      token: 'token-test',
    ),
  ).capturedRequest();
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
