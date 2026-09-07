import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:omao_app/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:omao_app/features/auth/presentation/screens/verification_code_screen.dart';
import 'package:omao_app/shared/widgets/pin_code_input.dart';
import 'package:go_router/go_router.dart';

import '../../../support/recording_http_adapter.dart';

void main() {
  testWidgets('auth.verification-code.resend-and-countdown', (tester) async {
    final notifier = _RecordingAuthNotifier();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authNotifierProvider.overrideWith(() => notifier)],
        child: const MaterialApp(
          home: VerificationCodeScreen(
            phone: '13812345678',
            title: '验证码登录',
            flow: VerificationCodeFlow.login,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('56 秒后再次发送'), findsOneWidget);
    await tester.pump(const Duration(seconds: 56));
    await tester.tap(find.text('再次发送'));
    await tester.pump();

    expect(notifier.sendCodeCalls, 1);
    expect(notifier.lastIsRegister, isFalse);
    expect(find.text('验证码已重新发送'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('auth.verification-code.flow-routes', (tester) async {
    String? returnedCode;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authNotifierProvider.overrideWith(_RecordingAuthNotifier.new),
        ],
        child: MaterialApp(
          home: Builder(
            builder:
                (context) => TextButton(
                  onPressed: () async {
                    returnedCode = await Navigator.of(context).push<String>(
                      MaterialPageRoute(
                        builder:
                            (_) => const VerificationCodeScreen(
                              phone: '13812345678',
                              title: '验证码注册',
                              flow: VerificationCodeFlow.register,
                            ),
                      ),
                    );
                  },
                  child: const Text('开始注册验证码'),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('开始注册验证码'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.descendant(
        of: find.byType(PinCodeInput),
        matching: find.byType(TextField),
      ),
      '123456',
    );
    await tester.pump();
    await tester.pump();

    expect(returnedCode, '123456');
  });

  testWidgets('auth.forgot-password.resets-and-routes', (tester) async {
    final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const ForgotPasswordScreen()),
        GoRoute(
          path: '/verification-code',
          name: RouteNames.verificationCode,
          builder: (_, state) {
            final extra = state.extra! as Map<String, dynamic>;
            return VerificationCodeScreen(
              phone: state.uri.queryParameters['phone']!,
              title: state.uri.queryParameters['title']!,
              flow: VerificationCodeFlow.fromRouteValue(
                state.uri.queryParameters['flow'],
              ),
              newPassword: extra['newPassword'] as String?,
            );
          },
        ),
        GoRoute(
          path: '/password-login',
          name: RouteNames.passwordLogin,
          builder: (_, _) => const Scaffold(body: Text('密码登录页')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWith(
            (_) => ApiClient(
              Dio(BaseOptions(responseType: ResponseType.json))
                ..httpClientAdapter = adapter,
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), '13812345678');
    await tester.enterText(find.byType(TextField).at(1), ' password-1 ');
    await tester.enterText(find.byType(TextField).at(2), ' password-1 ');
    await tester.pump();
    final fields =
        tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[0].controller!.text, '138 1234 5678');
    expect(fields[1].controller!.text, ' password-1 ');
    expect(fields[2].controller!.text, ' password-1 ');
    final sendCode = find.text('发送验证码');
    await tester.ensureVisible(sendCode);
    await tester.tap(sendCode);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(adapter.requests.first.path, '/auth/v2/forgot-pwd/send-code');
    expect(adapter.requests.first.data, {'mobile': '13812345678'});

    await tester.enterText(
      find.descendant(
        of: find.byType(PinCodeInput),
        matching: find.byType(TextField),
      ),
      '123456',
    );
    await tester.pump();
    await tester.pump();

    expect(adapter.requests, hasLength(2));
    expect(adapter.requests.last.path, '/auth/v2/forgotPwd');
    expect(adapter.requests.last.data, {
      'mobile': '13812345678',
      'code': '123456',
      'newPwd': 'password-1',
    });
    expect(find.text('密码重置成功'), findsOneWidget);

    await tester.tap(find.text('确定'));
    await tester.pump();
    await tester.pump();

    expect(find.text('密码登录页'), findsOneWidget);
  });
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

class _RecordingAuthNotifier extends AuthNotifier {
  int sendCodeCalls = 0;
  bool? lastIsRegister;

  @override
  AsyncValue<User?> build() => const AsyncData(null);

  @override
  Future<void> sendVerificationCode(
    String phone, {
    bool isRegister = false,
  }) async {
    sendCodeCalls += 1;
    lastIsRegister = isRegister;
  }
}
