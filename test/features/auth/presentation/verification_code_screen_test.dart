import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/presentation/screens/verification_code_screen.dart';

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

    await tester.enterText(find.byType(TextField), '123456');
    await tester.pumpAndSettle();

    expect(returnedCode, '123456');
  });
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
