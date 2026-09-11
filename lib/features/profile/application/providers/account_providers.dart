import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../domain/models/cancellation_session.dart';
import '../../../auth/application/providers/auth_providers.dart';
import '../../../../core/session/account_security_operation_scope.dart';
import 'profile_providers.dart';

part 'account_providers.g.dart';

@riverpod
class ChangePasswordNotifier extends _$ChangePasswordNotifier {
  @override
  FutureOr<void> build() {}

  Future<bool> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref
          .read(authNotifierProvider.notifier)
          .runAccountSecurityOperation(
            type: AccountSecurityOperationType.passwordChange,
            operation: (scope) async {
              await ref
                  .read(profileRepositoryProvider)
                  .changePassword(
                    oldPassword: oldPassword,
                    newPassword: newPassword,
                    options: scope.requestOptions(),
                  );
              scope.throwIfInvalid();
            },
          );
    });
    return !state.hasError;
  }

  Future<bool> changePasswordByCode({
    required String phone,
    required String code,
    required String newPassword,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref
          .read(authNotifierProvider.notifier)
          .runAccountSecurityOperation(
            type: AccountSecurityOperationType.passwordChange,
            operation: (scope) async {
              await ref
                  .read(profileRepositoryProvider)
                  .changePasswordByCode(
                    phone: phone,
                    code: code,
                    newPassword: newPassword,
                    options: scope.requestOptions(),
                  );
              scope.throwIfInvalid();
            },
          );
    });
    return !state.hasError;
  }
}

@riverpod
class DeactivateAccountNotifier extends _$DeactivateAccountNotifier {
  @override
  FutureOr<void> build() {}

  Future<bool> deactivate({
    required CancellationSession session,
    required String code,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref
          .read(authNotifierProvider.notifier)
          .deactivateAccount(
            submitDeactivation:
                (scope) => ref
                    .read(profileRepositoryProvider)
                    .deactivateAccount(
                      session: session,
                      code: code,
                      options: scope.requestOptions(),
                    ),
          );
    });
    return !state.hasError;
  }
}
