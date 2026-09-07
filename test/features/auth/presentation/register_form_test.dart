import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/presentation/screens/register_screen.dart';

void main() {
  testWidgets('auth.register.validation.rejects-invalid-input', (tester) async {
    final notifier = _RecordingAuthNotifier();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authNotifierProvider.overrideWith(() => notifier)],
        child: const MaterialApp(home: RegisterScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '13812345678');
    await tester.pump();
    await tester.tap(find.text('发送验证码'));
    await tester.pump();

    expect(notifier.sendCodeCalls, 0);
    expect(find.text('注册前请先阅读并同意相关协议'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });
}

class _RecordingAuthNotifier extends AuthNotifier {
  int sendCodeCalls = 0;

  @override
  AsyncValue<User?> build() => const AsyncData(null);

  @override
  Future<void> sendVerificationCode(
    String phone, {
    bool isRegister = false,
  }) async {
    sendCodeCalls += 1;
  }
}
