import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/auth_exception.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/presentation/screens/password_login_screen.dart';

void main() {
  testWidgets('auth.password-login.success-and-errors', (tester) async {
    final notifier = _PasswordAuthNotifier();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authNotifierProvider.overrideWith(() => notifier)],
        child: const MaterialApp(home: PasswordLoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '13812345678');
    await tester.enterText(fields.at(1), 'password-1');
    await tester.tap(find.bySemanticsLabel('同意用户协议与隐私政策'));
    await tester.pump();
    await tester.tap(find.text('登录'));
    await tester.pump();

    expect(notifier.lastPhone, '13812345678');
    expect(notifier.lastPassword, 'password-1');
    expect(notifier.state.value?.id, 'user-1');

    notifier.failNext = true;
    await tester.tap(find.text('登录'));
    await tester.pump();
    expect(find.text('密码错误'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    semantics.dispose();
  });
}

class _PasswordAuthNotifier extends AuthNotifier {
  String? lastPhone;
  String? lastPassword;
  bool failNext = false;

  @override
  AsyncValue<User?> build() => const AsyncData(null);

  @override
  Future<void> loginWithPassword({
    required String phone,
    required String password,
  }) async {
    lastPhone = phone;
    lastPassword = password;
    if (failNext) {
      state = AsyncError(
        const AuthException(code: AuthErrorCode.invalidPassword, message: ''),
        StackTrace.empty,
      );
      return;
    }
    state = const AsyncData(User(id: 'user-1', phone: '13812345678'));
  }
}
