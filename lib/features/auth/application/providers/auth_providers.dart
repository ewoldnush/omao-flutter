import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/session/account_security_operation_scope.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_shutdown_coordinator.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/storage/token_storage.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../data/auth_repository_impl.dart';
import '../../domain/models/auth_exception.dart';
import '../../domain/models/user.dart';
import '../../domain/models/verification_result.dart';
import '../../domain/models/verification_status.dart';
import '../../domain/repositories/auth_repository.dart';
import '../../../resonance/application/providers/player_providers.dart';
import '../../../resonance/application/providers/play_settings_providers.dart';
import '../../../device/application/control/device_control_providers.dart';
import '../../../controller/application/providers/background_device_control_providers.dart';

part 'auth_providers.g.dart';

@Riverpod(keepAlive: true)
AuthRepository authRepository(Ref ref) {
  return AuthRepositoryImpl(ref.watch(apiClientProvider), TokenStorage());
}

/// The application-wide termination sequence used by every auth exit path.
final sessionShutdownCoordinatorProvider = Provider<SessionShutdownCoordinator>(
  (ref) {
    return SessionShutdownCoordinator(
      lifecycle: ref.watch(sessionLifecycleProvider),
      taskRegistry: ref.watch(sessionTaskRegistryProvider),
      participants: [
        ref.watch(bleOutputSessionParticipantProvider),
        ref.watch(audioSessionParticipantProvider),
      ],
    );
  },
);

@Riverpod(keepAlive: true)
class AuthNotifier extends _$AuthNotifier {
  /// Serializes mutations to account-scoped storage.  A logout must finish
  /// clearing the old account before a subsequent login is allowed to save
  /// credentials for the new one.
  Future<void> _transitionTail = Future<void>.value();

  @override
  AsyncValue<User?> build() {
    _init();
    return const AsyncLoading();
  }

  Future<void> _init() async {
    await _runSerializedTransition(() async {
      final user = await ref.read(authRepositoryProvider).getCurrentUser();
      // switchUser 已经在 UserStorageNotifier._tryRestoreFromCache() 中
      // 用缓存的 userId 快速完成了。这里只在 userId 不同时才切换。
      if (user != null && user.id.trim().isNotEmpty) {
        await ref
            .read(userStorageNotifierProvider.notifier)
            .switchUser(user.id.trim(), force: true);
        _activateNewSession(user.id);
      }
      state = AsyncData(user);
    });
  }

  /// Refreshes the server-side account state.
  ///
  /// Normal UI refreshes tolerate a transient stale "unverified" response
  /// after in-app verification. Security-sensitive gates can opt out and must
  /// obey the server response.
  Future<User?> refreshCurrentUser({
    bool preserveVerifiedOnStaleResponse = true,
  }) async {
    return _runSerializedTransition(() async {
      final user = await ref.read(authRepositoryProvider).getCurrentUser();
      if (user != null && user.id.trim().isNotEmpty) {
        await _terminateDifferentActiveSession(user.id);
        await ref
            .read(userStorageNotifierProvider.notifier)
            .switchUser(user.id.trim(), force: true);
        _activateNewSession(user.id);
      } else if (ref.read(sessionLifecycleProvider).isActive) {
        // A refresh that no longer has a user is an auth exit, not merely a
        // UI-state update. Close outputs before clearing local account data.
        final storageTarget = _captureCurrentStorageTarget();
        final tokenTarget = TokenStorage().captureClearTarget();
        final termination = ref
            .read(sessionShutdownCoordinatorProvider)
            .terminate(SessionTerminationReason.forceLogout);
        state = const AsyncData(null);
        await _completeForceLogout(
          termination,
          storageTarget: storageTarget,
          tokenTarget: tokenTarget,
        );
        return null;
      }

      // 如果本地 state 已经是已认证，但服务端因异步延迟仍返回未认证，
      // 保留本地的认证状态，避免把用户刚完成的认证"吞掉"。
      final previous = state.valueOrNull;
      if (preserveVerifiedOnStaleResponse &&
          user != null &&
          previous != null &&
          previous.id == user.id &&
          previous.verificationStatus == VerificationStatus.verified &&
          user.verificationStatus == VerificationStatus.unverified) {
        state = AsyncData(
          user.copyWith(
            isVerified: true,
            verificationStatus: VerificationStatus.verified,
          ),
        );
        return state.valueOrNull;
      }

      state = AsyncData(user);
      return user;
    });
  }

  Future<void> loginWithCode({
    required String phone,
    required String code,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => _runSerializedTransition(() async {
        final user = await ref
            .read(authRepositoryProvider)
            .loginWithCode(phone: phone, code: code);
        await _onUserAuthenticated(user);
        return user;
      }),
    );
  }

  Future<void> loginWithPassword({
    required String phone,
    required String password,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => _runSerializedTransition(() async {
        final user = await ref
            .read(authRepositoryProvider)
            .loginWithPassword(phone: phone, password: password);
        await _onUserAuthenticated(user);
        return user;
      }),
    );
  }

  Future<void> register({
    required String phone,
    required String code,
    String? password,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => _runSerializedTransition(() async {
        final user = await ref
            .read(authRepositoryProvider)
            .register(phone: phone, code: code, password: password);
        await _onUserAuthenticated(user);
        return user;
      }),
    );
  }

  /// 注册并认证，但不更新 state（不触发 GoRouter 跳转）。
  /// 用于多步骤注册流程：先完成用户名/头像设置，再调用
  /// [finalizeRegistration] 触发导航。
  Future<User> registerOnly({
    required String phone,
    required String code,
    String? password,
  }) async {
    return _runSerializedTransition(() async {
      final user = await ref
          .read(authRepositoryProvider)
          .register(phone: phone, code: code, password: password);
      await _onUserAuthenticated(user);
      return user;
    });
  }

  /// 设置已认证用户状态，触发 GoRouter 跳转到首页。
  void finalizeRegistration(User user) {
    state = AsyncData(user);
  }

  /// 登录/注册成功后，初始化用户存储空间。
  Future<void> _onUserAuthenticated(User user) async {
    if (user.id.trim().isNotEmpty) {
      await _terminateDifferentActiveSession(user.id);
      await ref
          .read(userStorageNotifierProvider.notifier)
          .switchUser(user.id.trim(), force: true);
      _activateNewSession(user.id);
    }
  }

  Future<void> _terminateDifferentActiveSession(String userId) async {
    final lifecycle = ref.read(sessionLifecycleProvider);
    final activeUserId = lifecycle.snapshot.userId;
    if (lifecycle.isActive && activeUserId != userId.trim()) {
      await ref
          .read(sessionShutdownCoordinatorProvider)
          .terminate(SessionTerminationReason.accountSwitch);
    }
  }

  void _activateNewSession(String userId) {
    final lifecycle = ref.read(sessionLifecycleProvider);
    final wasActive = lifecycle.isActive;
    if (!wasActive) {
      lifecycle.beginSession(
        userId,
        storageEpoch: ref.read(userStorageEpochProvider),
      );
    }
    ref.read(authInterceptorProvider).beginSession(lifecycle.generation);
    // Gates start closed in the anonymous state. Every successful login,
    // including the first one after launch, explicitly enables a clean session.
    ref.read(signalModeNotifierProvider.notifier).activateSessionOutput();
    ref.read(backgroundDeviceControlProvider.notifier).activateSessionControl();
    ref.read(playerStateNotifierProvider.notifier).activateSessionPlayback();
  }

  Future<void> setupPassword(String password) async {
    await runAccountSecurityOperation<void>(
      type: AccountSecurityOperationType.passwordChange,
      operation: (scope) async {
        await ref
            .read(authRepositoryProvider)
            .setupPassword(
              password: password,
              request: scope.capturedRequest(),
            );
        scope.throwIfInvalid();
      },
    );
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData(current.copyWith(needsPasswordSetup: false));
    }
  }

  void updateNicknameLocally(String nickname) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(nickname: nickname));
  }

  Future<void> logout({bool purgeLocalData = false}) async {
    // Begin termination before waiting for any prior auth operation so the
    // output gate closes immediately when the user taps logout.
    final storageTarget = _captureCurrentStorageTarget();
    final tokenTarget = TokenStorage().captureClearTarget();
    final termination = ref
        .read(sessionShutdownCoordinatorProvider)
        .terminate(SessionTerminationReason.userLogout);
    await _runSerializedTransition(() async {
      try {
        await termination;
        try {
          // 保留显式队列清理，确保即使 participant 后续变更也不保留播放项。
          await ref.read(playerStateNotifierProvider.notifier).clearPlaylist();
        } catch (error, stackTrace) {
          AppLogger().error(
            '[Auth] clearPlaylist failed during logout',
            error: error,
            stackTrace: stackTrace,
          );
        }

        try {
          // 认证退出只能清理已捕获的 scope；缺失或失效时拒绝而非清理当前账号。
          await _clearCapturedStorage(
            storageTarget,
            deleteCurrentUserData: purgeLocalData,
          );
        } catch (error, stackTrace) {
          AppLogger().error(
            '[Auth] user storage clear failed during logout',
            error: error,
            stackTrace: stackTrace,
          );
        }

        try {
          // 本地已无输出且账号数据已清理；后端登出失败也不应阻断匿名态。
          await ref
              .read(authRepositoryProvider)
              .logout(credentials: await tokenTarget);
        } catch (error, stackTrace) {
          AppLogger().error(
            '[Auth] repository logout failed',
            error: error,
            stackTrace: stackTrace,
          );
        }

        try {
          await _clearCapturedToken(await tokenTarget);
        } catch (error, stackTrace) {
          AppLogger().error(
            '[Auth] token clear failed during logout',
            error: error,
            stackTrace: stackTrace,
          );
        }
      } finally {
        // Once termination began, UI authentication state must converge even
        // when local cleanup or the backend logout cannot be completed.
        state = const AsyncData(null);
      }
    });
  }

  /// Owns the full account-deactivation transaction.
  ///
  /// Local output is closed synchronously, while the auth transition remains
  /// locked until the cancellation request, server logout and scoped cleanup
  /// have all finished. The request gets frozen credentials for the revoked
  /// session; it never reads the token of a subsequently logged-in account.
  Future<void> deactivateAccount({
    required Future<void> Function(AccountSecurityOperationScope scope)
    submitDeactivation,
  }) {
    final lifecycle = ref.read(sessionLifecycleProvider);
    final lease = lifecycle.requireActiveLease();
    final storageTarget = _captureCurrentStorageTarget();
    final credentialsFuture = TokenStorage().captureClearTarget();
    final termination = ref
        .read(sessionShutdownCoordinatorProvider)
        .terminate(SessionTerminationReason.accountDeactivation);

    return _runSerializedTransition(() async {
      TokenClearTarget? verifiedCredentials;
      try {
        final credentials = await credentialsFuture;
        if (credentials == null || credentials.userId != lease.userId) {
          throw StateError(
            'The account deactivation credentials are no longer available',
          );
        }
        // This target is confirmed to belong to A and remains safe to revoke
        // even if the separate user-storage scope is unavailable.
        verifiedCredentials = credentials;
        if (storageTarget == null) {
          throw StateError(
            'The account deactivation storage scope is unavailable',
          );
        }
        final scope = AccountSecurityOperationScope(
          type: AccountSecurityOperationType.accountDeactivation,
          lease: lease,
          credentials: credentials,
          storageTarget: storageTarget,
          allowsTerminatedRequestDispatch: true,
        );
        await submitDeactivation(scope);
      } finally {
        try {
          await termination;
          try {
            await _clearCapturedStorage(
              storageTarget,
              deleteCurrentUserData: true,
            );
          } catch (error, stackTrace) {
            AppLogger().error(
              '[Auth] user storage clear failed after account deactivation',
              error: error,
              stackTrace: stackTrace,
            );
          }

          // A missing or mismatched target might belong to another account.
          // Do not send it to the server or remove it from storage.
          final credentials = verifiedCredentials;
          if (credentials != null) {
            try {
              await ref
                  .read(authRepositoryProvider)
                  .logout(credentials: credentials);
            } catch (error, stackTrace) {
              AppLogger().error(
                '[Auth] repository logout failed after account deactivation',
                error: error,
                stackTrace: stackTrace,
              );
            }
            try {
              await _clearCapturedToken(credentials);
            } catch (error, stackTrace) {
              AppLogger().error(
                '[Auth] token clear failed after account deactivation',
                error: error,
                stackTrace: stackTrace,
              );
            }
          }
        } finally {
          // The session gate has been closed above. Never leave the router in
          // the authenticated branch because an exit precondition failed.
          state = const AsyncData(null);
        }
      }
    });
  }

  /// Runs a sensitive account operation with credentials bound to the active
  /// session that initiated it.
  ///
  /// This reserves the authentication transition queue before awaiting token
  /// storage. A queued login/logout therefore cannot replace credentials while
  /// the operation is being prepared or submitted. If the active session
  /// changes before dispatch, the operation fails closed and sends no request.
  /// Callers must use [AccountSecurityOperationScope.capturedRequest] for every
  /// protected request and re-check the scope after their own async work.
  Future<T> runAccountSecurityOperation<T>({
    required AccountSecurityOperationType type,
    bool captureStorageTarget = false,
    required Future<T> Function(AccountSecurityOperationScope scope) operation,
  }) {
    final lifecycle = ref.read(sessionLifecycleProvider);
    final lease = lifecycle.requireActiveLease();
    final storageTarget =
        captureStorageTarget ? _captureCurrentStorageTarget() : null;
    final credentialsFuture = TokenStorage().captureClearTarget();

    return _runSerializedTransition(() async {
      final credentials = await credentialsFuture;
      if (credentials == null ||
          credentials.userId != lease.userId ||
          !lease.isCurrent) {
        throw StateError(
          'The account security operation scope is no longer available',
        );
      }
      if (captureStorageTarget && storageTarget == null) {
        throw StateError(
          'The account security storage scope is no longer available',
        );
      }

      return operation(
        AccountSecurityOperationScope(
          type: type,
          lease: lease,
          credentials: credentials,
          storageTarget: storageTarget,
        ),
      );
    });
  }

  /// Called by the network interceptor when the server returns 401 or
  /// a business code indicating the session was invalidated (e.g. logged
  /// in on another device). Clears local state without calling the logout
  /// API (token is already invalid on the server).
  void forceLogout({int? expectedSessionGeneration}) {
    final lifecycle = ref.read(sessionLifecycleProvider);
    if (!lifecycle.isActive ||
        (expectedSessionGeneration != null &&
            !lifecycle.isActiveGeneration(expectedSessionGeneration))) {
      return;
    }
    // 先关闭所有弹窗/对话框，防止遮罩阻止路由跳转到登录页。
    final navigator = rootNavigatorKey.currentState;
    if (navigator != null && navigator.mounted) {
      navigator.popUntil((route) => route.isFirst);
    }

    final storageTarget = _captureCurrentStorageTarget();
    final tokenTarget = TokenStorage().captureClearTarget();
    final termination = ref
        .read(sessionShutdownCoordinatorProvider)
        .terminate(SessionTerminationReason.forceLogout);
    // The output gate is already closed by terminate(). Move routing to the
    // anonymous branch immediately; storage cleanup may await platform I/O.
    state = const AsyncData(null);
    unawaited(
      _runSerializedTransition(
        () => _completeForceLogout(
          termination,
          storageTarget: storageTarget,
          tokenTarget: tokenTarget,
        ),
      ),
    );
  }

  Future<void> _completeForceLogout(
    Future<void> termination, {
    required UserStorageClearTarget? storageTarget,
    required Future<TokenClearTarget?> tokenTarget,
  }) async {
    await termination;
    try {
      await ref.read(playerStateNotifierProvider.notifier).clearPlaylist();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Auth] clearPlaylist failed during force logout',
        error: error,
        stackTrace: stackTrace,
      );
    }
    try {
      await _clearCapturedStorage(storageTarget);
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Auth] user storage clear failed during force logout',
        error: error,
        stackTrace: stackTrace,
      );
    }
    try {
      await _clearCapturedToken(await tokenTarget);
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Auth] token clear failed during force logout',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  UserStorageClearTarget? _captureCurrentStorageTarget() {
    final context = ref.read(sessionLifecycleProvider).activeResourceContext;
    if (context == null) return null;
    return ref
        .read(userStorageNotifierProvider.notifier)
        .captureClearTarget(context);
  }

  Future<void> _clearCapturedStorage(
    UserStorageClearTarget? target, {
    bool deleteCurrentUserData = false,
  }) async {
    if (target == null) {
      AppLogger().warning('[Auth] session storage scope unavailable; skipped');
      return;
    }
    final result = await ref
        .read(userStorageNotifierProvider.notifier)
        .clearSessionScope(
          target,
          deleteCurrentUserData: deleteCurrentUserData,
        );
    if (result == UserStorageClearResult.scopeMismatch) {
      AppLogger().warning('[Auth] stale session storage scope; skipped');
    }
  }

  Future<void> _clearCapturedToken(TokenClearTarget? target) async {
    if (target == null) {
      AppLogger().warning('[Auth] token cleanup target unavailable; skipped');
      return;
    }
    final cleared = await TokenStorage().clearIfMatches(target);
    if (!cleared) {
      AppLogger().warning('[Auth] token cleanup target no longer matches');
    }
  }

  Future<T> _runSerializedTransition<T>(Future<T> Function() operation) {
    final previous = _transitionTail;
    final completion = Completer<void>();
    _transitionTail = completion.future;
    return previous
        .catchError((_) {})
        .then((_) => operation())
        .whenComplete(completion.complete);
  }

  Future<VerificationResult> verifyIdentity({
    required String name,
    required String idNumber,
  }) async {
    final result = await runAccountSecurityOperation<VerificationResult>(
      type: AccountSecurityOperationType.identityUpdate,
      operation: (scope) async {
        final result = await ref
            .read(authRepositoryProvider)
            .verifyIdentity(
              name: name,
              idNumber: idNumber,
              request: scope.capturedRequest(),
            );
        scope.throwIfInvalid();
        return result;
      },
    );

    if (result.status == VerificationStatus.verified) {
      // 先本地标记已认证，下游立即生效
      final currentUser = state.valueOrNull;
      if (currentUser != null) {
        state = AsyncData(
          currentUser.copyWith(
            isVerified: true,
            verificationStatus: VerificationStatus.verified,
          ),
        );
      }
      // 尝试从服务端同步真实状态（不 await 失败也没关系——本地已是 verified）
      unawaited(refreshCurrentUser().catchError((_) => null));
    } else if (result.status == VerificationStatus.underage) {
      final currentUser = state.valueOrNull;
      if (currentUser != null) {
        state = AsyncData(
          currentUser.copyWith(
            isVerified: false,
            verificationStatus: VerificationStatus.underage,
          ),
        );
      }
    }

    return result;
  }

  Future<void> sendVerificationCode(
    String phone, {
    bool isRegister = false,
  }) async {
    await ref
        .read(authRepositoryProvider)
        .sendVerificationCode(phone, isRegister: isRegister);
  }

  /// 提取 AuthException 的展示信息
  String? get errorMessage {
    final error = state.error;
    if (error is AuthException) return error.displayMessage;
    if (error != null) return '操作失败，请重试';
    return null;
  }
}
