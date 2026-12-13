import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/logging/app_logger.dart';
import '../../domain/models/verification_status.dart';
import '../providers/auth_providers.dart';
import '../../presentation/widgets/identity_input_dialog.dart';
import '../../presentation/widgets/verification_prompt_dialog.dart';
import '../../presentation/widgets/verification_result_dialog.dart';

class VerificationGuard {
  /// [forceRemoteCheck] is for security-sensitive entry points. It refreshes
  /// the account from the server even when the local state is verified.
  static Future<bool> check(
    BuildContext context,
    WidgetRef ref, {
    bool forceRemoteCheck = false,
    bool Function()? isCurrent,
  }) async {
    bool valid() => context.mounted && (isCurrent?.call() ?? true);
    if (!context.mounted || !valid()) return false;
    try {
      var user = ref.read(authNotifierProvider).valueOrNull;

      if (user == null) {
        AppLogger().warning('[VerificationGuard] no user in state');
        return false;
      }

      if (_isVerified(user) && !forceRemoteCheck) {
        AppLogger().info('[VerificationGuard] local state already verified');
        return true;
      }

      user = await ref
          .read(authNotifierProvider.notifier)
          .refreshCurrentUser(
            preserveVerifiedOnStaleResponse: !forceRemoteCheck,
          );
      if (!context.mounted || !valid() || user == null) return false;

      if (_isVerified(user)) {
        AppLogger().info('[VerificationGuard] server state verified');
        return true;
      }

      if (user.verificationStatus == VerificationStatus.underage) {
        if (!context.mounted || !valid()) return false;
        await VerificationResultDialog.showUnderage(context);
        return false;
      }

      // Show prompt dialog
      if (!context.mounted || !valid()) return false;
      final shouldVerify = await VerificationPromptDialog.show(context);
      if (!context.mounted || !valid() || shouldVerify != true) return false;

      // Show identity input dialog
      if (!context.mounted || !valid()) return false;
      final identityData = await IdentityInputDialog.show(context);
      if (!context.mounted || !valid() || identityData == null) return false;

      // Perform verification
      final result = await ref
          .read(authNotifierProvider.notifier)
          .verifyIdentity(
            name: identityData.name,
            idNumber: identityData.idNumber,
          );

      AppLogger().info(
        '[VerificationGuard] verify result: ${result.status}, '
        'message=${result.message}',
      );

      if (!context.mounted || !valid()) return false;

      switch (result.status) {
        case VerificationStatus.verified:
          await VerificationResultDialog.showSuccess(context);
          return true;
        case VerificationStatus.underage:
          await VerificationResultDialog.showUnderage(context);
          return false;
        case VerificationStatus.failed:
          await VerificationResultDialog.showFailed(context);
          return false;
        case VerificationStatus.unverified:
          return false;
      }
    } catch (error, stackTrace) {
      AppLogger().error(
        '[VerificationGuard] unexpected error',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted && valid()) {
        await VerificationResultDialog.showFailed(context);
      }
      return false;
    }
  }

  static bool _isVerified(dynamic user) {
    return user.isVerified == true ||
        user.verificationStatus == VerificationStatus.verified;
  }
}
