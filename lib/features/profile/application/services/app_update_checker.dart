import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../../auth/application/providers/auth_providers.dart';
import 'app_update_coordinator.dart';

part 'app_update_checker.g.dart';

/// 登录态下自动检查更新（冷启动 / 登录后一次）。
///
/// 实际检查与弹窗由 [AppUpdateCoordinator] 统一处理。
@Riverpod(keepAlive: true)
class AppUpdateChecker extends _$AppUpdateChecker {
  static const _authFlowRoutes = {
    '/startup',
    '/login',
    '/password-login',
    '/register',
    '/verification-code',
    '/setup-password',
    '/forgot-password',
  };

  static const _routePollInterval = Duration(milliseconds: 250);
  static const _maxApiAttempts = 3;
  static const _apiRetryInterval = Duration(seconds: 2);

  String? _lastCheckedUserId;

  @override
  void build() {
    final authState = ref.watch(authNotifierProvider);
    final user = authState.valueOrNull;
    final userId = user?.id.trim();
    final userStorageState = ref.watch(userStorageNotifierProvider);

    // 仅登出 / 无用户时重置；storage 短暂 loading 不清除，避免切页后重复自动弹窗。
    if (userId == null || userId.isEmpty) {
      _lastCheckedUserId = null;
      return;
    }

    if (userStorageState.valueOrNull == null) {
      return;
    }

    if (_lastCheckedUserId == userId) {
      return;
    }
    _lastCheckedUserId = userId;

    unawaited(_runAutoCheck(userId: userId));
  }

  Future<void> _runAutoCheck({required String userId}) async {
    if (!await _waitForPostAuthRoute(userId: userId)) {
      return;
    }

    for (var attempt = 1; attempt <= _maxApiAttempts; attempt++) {
      final authUser = ref.read(authNotifierProvider).valueOrNull;
      if (authUser?.id.trim() != userId) {
        return;
      }

      final context = rootNavigatorKey.currentContext;
      if (context == null || !context.mounted) {
        return;
      }

      try {
        final succeeded =
            await ref.read(appUpdateCoordinatorProvider.notifier).runAutoCheck(
              context,
            );
        if (succeeded) {
          return;
        }
      } catch (error, stackTrace) {
        AppLogger().warning('[AppUpdateChecker] auto check failed: $error');
        AppLogger().debug('[AppUpdateChecker] stackTrace: $stackTrace');
      }

      if (attempt < _maxApiAttempts) {
        await Future<void>.delayed(_apiRetryInterval);
      }
    }

    AppLogger().warning(
      '[AppUpdateChecker] gave up after $_maxApiAttempts auto attempts',
    );
  }

  Future<bool> _waitForPostAuthRoute({required String userId}) async {
    while (true) {
      await Future<void>.delayed(_routePollInterval);

      final authUser = ref.read(authNotifierProvider).valueOrNull;
      if (authUser?.id.trim() != userId) {
        return false;
      }

      final context = rootNavigatorKey.currentContext;
      if (context == null || !context.mounted) {
        continue;
      }

      final location = _currentLocation(context);
      if (location == null || _authFlowRoutes.contains(location)) {
        continue;
      }

      return true;
    }
  }

  String? _currentLocation(BuildContext context) {
    try {
      return GoRouter.of(context).state.matchedLocation;
    } catch (_) {
      return null;
    }
  }
}
