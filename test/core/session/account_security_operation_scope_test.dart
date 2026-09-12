import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/account_security_operation_scope.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/token_storage.dart';

void main() {
  group('core.session.account-security-operation-scope', () {
    test('takes-frozen-options-only-once', () {
      final lifecycle = SessionLifecycle()..beginSession('user-a');
      final request = _scope(lifecycle).capturedRequest();

      expect(request.takeOptions().headers?['satoken'], 'token-a');
      expect(request.takeOptions, throwsA(isA<StateError>()));
    });

    test('rejects-options-taken-after-session-ends', () {
      final lifecycle = SessionLifecycle()..beginSession('user-a');
      final request = _scope(lifecycle).capturedRequest();
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );

      expect(request.takeOptions, throwsA(isA<StateError>()));
      lifecycle.completeTermination(termination);
    });

    test('deactivation-can-take-frozen-options-after-output-closes', () {
      final lifecycle = SessionLifecycle()..beginSession('user-a');
      final request =
          _scope(
            lifecycle,
            allowsTerminatedRequestDispatch: true,
          ).capturedRequest();
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountDeactivation,
      );

      expect(request.takeOptions().headers?['satoken'], 'token-a');
      expect(request.takeOptions, throwsA(isA<StateError>()));
      lifecycle.completeTermination(termination);
    });
  });
}

AccountSecurityOperationScope _scope(
  SessionLifecycle lifecycle, {
  bool allowsTerminatedRequestDispatch = false,
}) {
  return AccountSecurityOperationScope(
    type: AccountSecurityOperationType.passwordChange,
    lease: lifecycle.requireActiveLease(),
    credentials: const TokenClearTarget(userId: 'user-a', token: 'token-a'),
    allowsTerminatedRequestDispatch: allowsTerminatedRequestDispatch,
  );
}
