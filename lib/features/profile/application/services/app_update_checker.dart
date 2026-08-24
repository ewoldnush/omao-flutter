import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../../auth/application/providers/auth_providers.dart';
import '../providers/profile_providers.dart';
import '../../presentation/widgets/app_update_dialog.dart';

part 'app_update_checker.g.dart';

/// 登录态下自动检查更新：
/// - 冷启动恢复登录后检查一次
/// - 登录/注册进入完成后检查一次
///
/// 无新版本时静默；有新版本才弹对话框。
/// 订阅在 [OmaoApp] 顶层完成（`ref.watch`），与 sessionHeartbeat 同样常驻。
@Riverpod(keepAlive: true)
class AppUpdateChecker extends _$AppUpdateChecker {
  String? _lastCheckedUserId;
  int _checkGeneration = 0;

  @override
  void build() {
    final authState = ref.watch(authNotifierProvider);
    final user = authState.valueOrNull;
    final userId = user?.id.trim();
    final userStorageState = ref.watch(userStorageNotifierProvider);

    if (userId == null ||
        userId.isEmpty ||
        userStorageState.valueOrNull == null) {
      _lastCheckedUserId = null;
      return;
    }

    if (_lastCheckedUserId == userId) {
      return;
    }
    _lastCheckedUserId = userId;

    final generation = ++_checkGeneration;
    unawaited(_checkAfterReady(userId: userId, generation: generation));
  }

  Future<void> _checkAfterReady({
    required String userId,
    required int generation,
  }) async {
    // 等启动页/登录跳转完成后再弹窗，避免盖在 startup 上。
    for (var attempt = 0; attempt < 40; attempt++) {
      if (generation != _checkGeneration) {
        return;
      }

      await Future<void>.delayed(const Duration(milliseconds: 250));

      final authUser = ref.read(authNotifierProvider).valueOrNull;
      if (authUser?.id.trim() != userId) {
        return;
      }

      final context = rootNavigatorKey.currentContext;
      if (context == null || !context.mounted) {
        continue;
      }

      final location = _currentLocation(context);
      if (location == null ||
          location == '/startup' ||
          location == '/login' ||
          location == '/password-login' ||
          location == '/register' ||
          location == '/verification-code' ||
          location == '/setup-password' ||
          location == '/forgot-password') {
        continue;
      }

      await _runCheck(context, userId: userId, generation: generation);
      return;
    }

    AppLogger().warning(
      '[AppUpdateChecker] timed out waiting for post-login route',
    );
  }

  Future<void> _runCheck(
    BuildContext context, {
    required String userId,
    required int generation,
  }) async {
    try {
      AppLogger().info('[AppUpdateChecker] checking update for userId=$userId');
      ref.invalidate(appVersionProvider);
      final version = await ref.read(appVersionProvider.future);
      if (generation != _checkGeneration) {
        return;
      }
      if (!context.mounted) {
        return;
      }
      if (ref.read(authNotifierProvider).valueOrNull?.id.trim() != userId) {
        return;
      }

      await presentAppUpdate(
        context,
        version,
        notifyWhenUpToDate: false,
      );
    } catch (error, stackTrace) {
      AppLogger().warning('[AppUpdateChecker] check failed: $error');
      AppLogger().debug('[AppUpdateChecker] stackTrace: $stackTrace');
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
