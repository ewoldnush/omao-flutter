import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/account_security_operation_scope.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/token_storage.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/cancellation_session.dart';
import 'package:omao_app/features/profile/presentation/screens/deactivate_account_screen.dart';

import '../../../support/fake_profile_repository.dart';

void main() {
  testWidgets('account.deactivate.screen-requests-code-and-confirms', (
    tester,
  ) async {
    String? requestedPhone;
    (CancellationSession, String)? submitted;
    var logoutCalls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileRepositoryProvider.overrideWith(
            (ref) => FakeProfileRepository(
              onSendDeactivateCode: (phone) async {
                requestedPhone = phone;
                return CancellationSession.fromJson({'mobile': phone});
              },
              onDeactivateAccount: (session, code) async {
                submitted = (session, code);
              },
            ),
          ),
          authNotifierProvider.overrideWith(
            () => _LogoutTrackingNotifier(() => logoutCalls += 1),
          ),
        ],
        child: const MaterialApp(home: DeactivateAccountScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '13812345678');
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取验证码'));
    await tester.pump();
    await tester.pump();
    expect(requestedPhone, '13812345678');
    expect(find.textContaining('已发送'), findsOneWidget);

    await tester.enterText(fields.at(1), '654321');
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定注销'));
    await tester.pumpAndSettle();
    expect(find.text('是否要一键导出目前资源'), findsOneWidget);

    await tester.tap(find.text('直接注销'));
    await tester.pumpAndSettle();
    expect(find.textContaining('账号信息将无法恢复'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(submitted?.$1.mobile, '13812345678');
    expect(submitted?.$2, '654321');
    expect(logoutCalls, 1);
  });

  testWidgets('account.deactivate.export-choice.cancel-keeps-account', (
    tester,
  ) async {
    var deactivateCalls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileRepositoryProvider.overrideWith(
            (ref) => FakeProfileRepository(
              onSendDeactivateCode:
                  (phone) async =>
                      CancellationSession.fromJson({'mobile': phone}),
              onDeactivateAccount: (_, __) async => deactivateCalls += 1,
            ),
          ),
          authNotifierProvider.overrideWith(_LogoutTrackingNotifier.new),
        ],
        child: const MaterialApp(home: DeactivateAccountScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '13812345678');
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取验证码'));
    await tester.pump();
    await tester.pump();
    await tester.enterText(fields.at(1), '123456');
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定注销'));
    await tester.pumpAndSettle();

    expect(find.text('一键导出'), findsOneWidget);
    await tester.tap(find.text('直接注销'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();

    expect(deactivateCalls, 0);
    expect(find.text('注销账号'), findsOneWidget);
  });
}

class _LogoutTrackingNotifier extends AuthNotifier {
  _LogoutTrackingNotifier([this.onLogout]);

  final VoidCallback? onLogout;

  @override
  AsyncValue<User?> build() =>
      const AsyncData(User(id: 'user-1', phone: '13812345678'));

  @override
  @override
  Future<void> deactivateAccount({
    required Future<void> Function(AccountSecurityOperationScope scope)
    submitDeactivation,
  }) async {
    final lifecycle = SessionLifecycle()..beginSession('user-1');
    await submitDeactivation(
      AccountSecurityOperationScope(
        type: AccountSecurityOperationType.accountDeactivation,
        lease: lifecycle.requireActiveLease(),
        credentials: const TokenClearTarget(userId: 'user-1', token: 'token-1'),
        allowsTerminatedRequestDispatch: true,
      ),
    );
    onLogout?.call();
  }
}
