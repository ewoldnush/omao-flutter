import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/account_security_operation_scope.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/token_storage.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/presentation/screens/change_password_code_screen.dart';

import '../../../support/fake_profile_repository.dart';

void main() {
  testWidgets('account.password.code.screen-sends-and-submits', (tester) async {
    (String, String, String)? submitted;
    String? sentPhone;
    final authNotifier = _SecurityOperationAuthNotifier();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileRepositoryProvider.overrideWith(
            (ref) => FakeProfileRepository(
              onChangePasswordByCode: (phone, code, password) async {
                submitted = (phone, code, password);
              },
              onSendPasswordResetCode: (phone) async => sentPhone = phone,
            ),
          ),
          authNotifierProvider.overrideWith(() => authNotifier),
        ],
        child: const MaterialApp(home: ChangePasswordCodeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '13812345678');
    await tester.pump();
    await tester.tap(find.text('获取验证码'));
    await tester.pump();
    expect(sentPhone, '13812345678');
    await tester.enterText(fields.at(1), '123456');
    await tester.enterText(fields.at(2), 'password-1');
    await tester.enterText(fields.at(3), 'password-1');
    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(submitted, ('13812345678', '123456', 'password-1'));
    expect(authNotifier.forceLogoutGenerations, [1]);
  });

  testWidgets('account.password.code.validation-rejects-mismatch', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileRepositoryProvider.overrideWith(
            (ref) => FakeProfileRepository(
              onChangePasswordByCode: (_, __, ___) async => calls += 1,
            ),
          ),
        ],
        child: const MaterialApp(home: ChangePasswordCodeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(2), 'password-1');
    await tester.enterText(fields.at(3), 'password-2');
    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(calls, 0);
    expect(find.text('两次输入的密码不一致'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });
}

class _SecurityOperationAuthNotifier extends AuthNotifier {
  final forceLogoutGenerations = <int?>[];

  @override
  AsyncValue<User?> build() =>
      const AsyncData(User(id: 'test-user', phone: '13812345678'));

  @override
  Future<T> runAccountSecurityOperation<T>({
    required AccountSecurityOperationType type,
    bool captureStorageTarget = false,
    required Future<T> Function(AccountSecurityOperationScope scope) operation,
  }) {
    final lifecycle = SessionLifecycle()..beginSession('test-user');
    return operation(
      AccountSecurityOperationScope(
        type: type,
        lease: lifecycle.requireActiveLease(),
        credentials: const TokenClearTarget(
          userId: 'test-user',
          token: 'token-test',
        ),
      ),
    );
  }

  @override
  void forceLogout({int? expectedSessionGeneration}) {
    forceLogoutGenerations.add(expectedSessionGeneration);
  }
}
