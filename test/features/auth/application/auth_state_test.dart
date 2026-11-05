import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/account_security_operation_scope.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/session/session_shutdown_coordinator.dart';
import 'package:omao_app/core/storage/token_storage.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_result.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';
import 'package:omao_app/features/auth/domain/repositories/auth_repository.dart';
import 'package:omao_app/features/controller/application/providers/background_device_control_providers.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/device/application/control/device_control_providers.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  const signedInUser = User(
    id: 'user-1',
    phone: '13812345678',
    verificationStatus: VerificationStatus.unverified,
  );
  const switchedUser = User(
    id: 'user-2',
    phone: '13912345678',
    verificationStatus: VerificationStatus.unverified,
  );

  test('auth.login.provider-updates-session', () async {
    final repository = _FakeAuthRepository(
      currentUsers: [null],
      loginUser: signedInUser,
    );
    final tracking = _Tracking();
    final container = _container(repository, tracking);
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    await container
        .read(authNotifierProvider.notifier)
        .loginWithCode(phone: '13812345678', code: '123456');

    expect(container.read(authNotifierProvider).value, signedInUser);
    expect(tracking.switchedUserIds, ['user-1']);
    expect(tracking.signalActivationCalls, 1);
    expect(tracking.backgroundActivationCalls, 1);
    expect(tracking.playerActivationCalls, 1);
  });

  test('auth.logout.success.clears-session', () async {
    final repository = _FakeAuthRepository(currentUsers: [signedInUser]);
    final tracking = _Tracking();
    final container = _container(repository, tracking);
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    await container.read(authNotifierProvider.notifier).logout();

    expect(repository.logoutCalls, 1);
    expect(tracking.clearCalls, 1);
    expect(tracking.playerClearCalls, 1);
    expect(container.read(authNotifierProvider).valueOrNull, isNull);
    expect(tracking.terminationReasons, [SessionTerminationReason.userLogout]);
  });

  test(
    'auth.security-operation.freezes-credentials-and-blocks-login',
    () async {
      SharedPreferences.setMockInitialValues({
        'auth_token': 'token-user-1',
        'current_user_id': 'user-1',
      });
      final operationStarted = Completer<void>();
      final finishOperation = Completer<void>();
      final repository = _FakeAuthRepository(
        currentUsers: [signedInUser],
        loginUser: switchedUser,
        loginToken: 'token-user-2',
      );
      final container = _container(repository, _Tracking());
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      final operation = container
          .read(authNotifierProvider.notifier)
          .runAccountSecurityOperation<void>(
            type: AccountSecurityOperationType.passwordChange,
            operation: (scope) async {
              expect(scope.credentials.userId, 'user-1');
              expect(scope.credentials.token, 'token-user-1');
              final options = scope.capturedRequest().takeOptions();
              expect(options.headers?['satoken'], 'token-user-1');
              operationStarted.complete();
              await finishOperation.future;
              scope.throwIfInvalid();
            },
          );
      await operationStarted.future;

      final login = container
          .read(authNotifierProvider.notifier)
          .loginWithCode(phone: '13912345678', code: '123456');
      await Future<void>.delayed(Duration.zero);
      expect(repository.loginCalls, 0);

      finishOperation.complete();
      await operation;
      await login;

      expect(repository.loginCalls, 1);
      expect(container.read(authNotifierProvider).valueOrNull, switchedUser);
    },
  );

  test('auth.security-operation.rejects-request-after-session-ends', () async {
    SharedPreferences.setMockInitialValues({
      'auth_token': 'token-user-1',
      'current_user_id': 'user-1',
    });
    final operationStarted = Completer<void>();
    final continueOperation = Completer<void>();
    final tracking = _Tracking();
    final container = _container(
      _FakeAuthRepository(currentUsers: [signedInUser]),
      tracking,
    );
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    final operation = container
        .read(authNotifierProvider.notifier)
        .runAccountSecurityOperation<void>(
          type: AccountSecurityOperationType.deviceUnbind,
          operation: (scope) async {
            operationStarted.complete();
            await continueOperation.future;
            final request = scope.capturedRequest();
            request.takeOptions();
          },
        );
    await operationStarted.future;

    container.read(authNotifierProvider.notifier).forceLogout();
    continueOperation.complete();

    await expectLater(operation, throwsA(isA<StateError>()));
    await tracking.storageClearStarted.future;
    await Future<void>.delayed(Duration.zero);
  });

  test('auth.refresh-preserves-verified-state', () async {
    const verified = User(
      id: 'user-1',
      phone: '13812345678',
      isVerified: true,
      verificationStatus: VerificationStatus.verified,
    );
    final repository = _FakeAuthRepository(
      currentUsers: [verified, signedInUser],
    );
    final container = _container(repository, _Tracking());
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    final refreshed =
        await container
            .read(authNotifierProvider.notifier)
            .refreshCurrentUser();

    expect(refreshed?.verificationStatus, VerificationStatus.verified);
    expect(refreshed?.isVerified, isTrue);
  });

  test(
    'auth.refresh-without-user.terminates-active-session-and-clears-data',
    () async {
      final tracking = _Tracking();
      final container = _container(
        _FakeAuthRepository(currentUsers: [signedInUser, null]),
        tracking,
      );
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      final refreshed =
          await container
              .read(authNotifierProvider.notifier)
              .refreshCurrentUser();

      expect(refreshed, isNull);
      expect(container.read(authNotifierProvider).valueOrNull, isNull);
      expect(tracking.terminationReasons, [
        SessionTerminationReason.forceLogout,
      ]);
      expect(tracking.playerClearCalls, 1);
      expect(tracking.clearCalls, 1);
      expect(container.read(sessionLifecycleProvider).isActive, isFalse);
    },
  );

  test('auth.identity-verification.provider-updates-state', () async {
    await TokenStorage().saveToken('token-user-1');
    await TokenStorage().saveCurrentUserId('user-1');
    final repository = _FakeAuthRepository(
      currentUsers: [signedInUser, signedInUser],
      verificationResult: const VerificationResult(
        status: VerificationStatus.verified,
      ),
    );
    final container = _container(repository, _Tracking());
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    final result = await container
        .read(authNotifierProvider.notifier)
        .verifyIdentity(name: '小猫', idNumber: '123456789012345678');

    expect(result.status, VerificationStatus.verified);
    expect(container.read(authNotifierProvider).value?.isVerified, isTrue);
    expect(
      container.read(authNotifierProvider).value?.verificationStatus,
      VerificationStatus.verified,
    );
  });

  test('auth.logout.provider.failure-clears-user-data', () async {
    final repository = _FakeAuthRepository(
      currentUsers: [signedInUser],
      logoutError: StateError('server unavailable'),
    );
    final tracking = _Tracking();
    final container = _container(repository, tracking);
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    await container.read(authNotifierProvider.notifier).logout();

    expect(repository.logoutCalls, 1);
    expect(tracking.clearCalls, 1);
    expect(container.read(authNotifierProvider).valueOrNull, isNull);
    expect(tracking.terminationReasons, [SessionTerminationReason.userLogout]);
  });

  test('auth.logout.storage-cleanup-failure-still-clears-ui-state', () async {
    final tracking = _Tracking()..storageClearError = StateError('disk error');
    final container = _container(
      _FakeAuthRepository(currentUsers: [signedInUser]),
      tracking,
    );
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    await container.read(authNotifierProvider.notifier).logout();

    expect(container.read(authNotifierProvider).valueOrNull, isNull);
    expect(container.read(sessionLifecycleProvider).isActive, isFalse);
  });

  test('auth.force-logout.clears-state-and-user-data', () async {
    final tracking = _Tracking();
    final container = _container(
      _FakeAuthRepository(currentUsers: [signedInUser]),
      tracking,
    );
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    container.read(authNotifierProvider.notifier).forceLogout();
    await Future<void>.delayed(Duration.zero);

    expect(tracking.clearCalls, 1);
    expect(tracking.playerClearCalls, 1);
    expect(container.read(authNotifierProvider).valueOrNull, isNull);
    expect(tracking.terminationReasons, [SessionTerminationReason.forceLogout]);
  });

  test(
    'auth.force-logout.cleanup-finishes-before-a-new-login-can-start',
    () async {
      final tracking = _Tracking()..blockStorageClear();
      final repository = _FakeAuthRepository(
        currentUsers: [signedInUser],
        loginUser: switchedUser,
        loginToken: 'token-user-2',
      );
      final container = _container(repository, tracking);
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      container.read(authNotifierProvider.notifier).forceLogout();
      await tracking.storageClearStarted.future;
      final login = container
          .read(authNotifierProvider.notifier)
          .loginWithCode(phone: '13912345678', code: '123456');
      await Future<void>.delayed(Duration.zero);

      expect(repository.loginCalls, 0);
      tracking.finishStorageClear();
      await login;

      expect(repository.loginCalls, 1);
      expect(container.read(authNotifierProvider).valueOrNull, switchedUser);
      expect(tracking.clearCalls, 1);
      expect(tracking.switchedUserIds, ['user-1', 'user-2']);
      expect(await TokenStorage().getToken(), 'token-user-2');
    },
  );

  test('auth.logout.cleanup-finishes-before-a-new-login-can-start', () async {
    final tracking = _Tracking()..blockStorageClear();
    final repository = _FakeAuthRepository(
      currentUsers: [signedInUser],
      loginUser: switchedUser,
      loginToken: 'token-user-2',
    );
    final container = _container(repository, tracking);
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    final logout = container.read(authNotifierProvider.notifier).logout();
    await tracking.storageClearStarted.future;
    final login = container
        .read(authNotifierProvider.notifier)
        .loginWithCode(phone: '13912345678', code: '123456');
    await Future<void>.delayed(Duration.zero);

    expect(repository.loginCalls, 0);
    tracking.finishStorageClear();
    await logout;
    await login;

    expect(repository.loginCalls, 1);
    expect(container.read(authNotifierProvider).valueOrNull, switchedUser);
    expect(tracking.clearCalls, 1);
    expect(await TokenStorage().getToken(), 'token-user-2');
  });

  test('auth.force-logout.ignores-a-stale-session-generation', () async {
    final tracking = _Tracking();
    final container = _container(
      _FakeAuthRepository(currentUsers: [signedInUser]),
      tracking,
    );
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);
    final activeGeneration =
        container.read(sessionLifecycleProvider).generation;

    container
        .read(authNotifierProvider.notifier)
        .forceLogout(expectedSessionGeneration: activeGeneration - 1);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(authNotifierProvider).valueOrNull, signedInUser);
    expect(tracking.terminationReasons, isEmpty);
  });

  test('auth.account-deactivation.closes-output-before-local-logout', () async {
    await TokenStorage().saveToken('token-user-1');
    await TokenStorage().saveCurrentUserId('user-1');
    final tracking = _Tracking();
    final repository = _FakeAuthRepository(currentUsers: [signedInUser]);
    final container = _container(repository, tracking);
    addTearDown(container.dispose);
    await _waitForInitialAuth(container);

    var submitted = false;
    await container
        .read(authNotifierProvider.notifier)
        .deactivateAccount(
          submitDeactivation: (scope) async {
            expect(
              scope.capturedRequest().takeOptions().headers?['satoken'],
              'token-user-1',
            );
            await TokenStorage().saveToken('token-user-2');
            await TokenStorage().saveCurrentUserId('user-2');
            submitted = true;
          },
        );

    expect(tracking.terminationReasons, [
      SessionTerminationReason.accountDeactivation,
    ]);
    expect(
      container.read(sessionLifecycleProvider).snapshot.status,
      SessionStatus.anonymous,
    );

    expect(tracking.terminationReasons, [
      SessionTerminationReason.accountDeactivation,
    ]);
    expect(submitted, isTrue);
    expect(tracking.clearCalls, 1);
    expect(repository.logoutCalls, 1);
    expect(await TokenStorage().getToken(), 'token-user-2');
  });

  test(
    'auth.account-deactivation.failure-keeps-login-queued-and-preserves-relogin-token',
    () async {
      await TokenStorage().saveToken('token-user-1');
      await TokenStorage().saveCurrentUserId('user-1');
      final tracking = _Tracking()..blockStorageClear();
      final requestStarted = Completer<void>();
      final requestFailure = Completer<void>();
      final repository = _FakeAuthRepository(
        currentUsers: [signedInUser],
        loginUser: switchedUser,
        loginToken: 'token-user-2',
      );
      final container = _container(repository, tracking);
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      final deactivation = container
          .read(authNotifierProvider.notifier)
          .deactivateAccount(
            submitDeactivation: (scope) async {
              expect(
                scope.capturedRequest().takeOptions().headers?['satoken'],
                'token-user-1',
              );
              requestStarted.complete();
              await requestFailure.future;
            },
          );
      await requestStarted.future;

      final login = container
          .read(authNotifierProvider.notifier)
          .loginWithCode(phone: '13912345678', code: '123456');
      await Future<void>.delayed(Duration.zero);
      expect(repository.loginCalls, 0);

      // Same-account re-login is also a new credential generation. The old
      // deactivation cleanup must not remove this replacement token.
      await TokenStorage().saveToken('token-user-1-new');
      requestFailure.completeError(StateError('deactivate timeout'));
      await tracking.storageClearStarted.future;
      expect(await TokenStorage().getToken(), 'token-user-1-new');
      expect(repository.loginCalls, 0);

      tracking.finishStorageClear();
      await expectLater(deactivation, throwsA(isA<StateError>()));
      await login;

      expect(repository.loginCalls, 1);
      expect(await TokenStorage().getToken(), 'token-user-2');
    },
  );

  test(
    'auth.account-deactivation.missing-credentials-still-clears-ui-state',
    () async {
      final tracking = _Tracking();
      final repository = _FakeAuthRepository(currentUsers: [signedInUser]);
      final container = _container(repository, tracking);
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      await expectLater(
        container
            .read(authNotifierProvider.notifier)
            .deactivateAccount(
              submitDeactivation: (_) async => fail('must not submit'),
            ),
        throwsA(isA<StateError>()),
      );

      expect(container.read(authNotifierProvider).valueOrNull, isNull);
      expect(
        container.read(sessionLifecycleProvider).snapshot.status,
        SessionStatus.anonymous,
      );
      expect(tracking.clearCalls, 1);
      expect(repository.logoutCalls, 0);
    },
  );

  test(
    'auth.account-deactivation.mismatched-credentials-preserve-other-token',
    () async {
      await TokenStorage().saveToken('token-user-2');
      await TokenStorage().saveCurrentUserId('user-2');
      final tracking = _Tracking();
      final repository = _FakeAuthRepository(currentUsers: [signedInUser]);
      final container = _container(repository, tracking);
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      await expectLater(
        container
            .read(authNotifierProvider.notifier)
            .deactivateAccount(
              submitDeactivation: (_) async => fail('must not submit'),
            ),
        throwsA(isA<StateError>()),
      );

      expect(container.read(authNotifierProvider).valueOrNull, isNull);
      expect(await TokenStorage().getToken(), 'token-user-2');
      expect(repository.logoutCalls, 0);
    },
  );

  test(
    'auth.account-deactivation.missing-storage-scope-revokes-captured-token',
    () async {
      await TokenStorage().saveToken('token-user-1');
      await TokenStorage().saveCurrentUserId('user-1');
      final tracking = _Tracking()..storageScopeUnavailable = true;
      final repository = _FakeAuthRepository(currentUsers: [signedInUser]);
      final container = _container(repository, tracking);
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      await expectLater(
        container
            .read(authNotifierProvider.notifier)
            .deactivateAccount(
              submitDeactivation: (_) async => fail('must not submit'),
            ),
        throwsA(isA<StateError>()),
      );

      expect(container.read(authNotifierProvider).valueOrNull, isNull);
      expect(await TokenStorage().getToken(), isNull);
      expect(repository.logoutCalls, 1);
    },
  );

  test(
    'auth.account-deactivation.storage-cleanup-failure-still-clears-ui-state',
    () async {
      await TokenStorage().saveToken('token-user-1');
      await TokenStorage().saveCurrentUserId('user-1');
      final tracking =
          _Tracking()..storageClearError = StateError('disk error');
      final repository = _FakeAuthRepository(currentUsers: [signedInUser]);
      final container = _container(repository, tracking);
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      await container
          .read(authNotifierProvider.notifier)
          .deactivateAccount(submitDeactivation: (_) async {});

      expect(container.read(authNotifierProvider).valueOrNull, isNull);
      expect(repository.logoutCalls, 1);
      expect(await TokenStorage().getToken(), isNull);
    },
  );

  test(
    'auth.account-switch.terminates-old-session-before-activating-new-one',
    () async {
      final tracking = _Tracking();
      final container = _container(
        _FakeAuthRepository(
          currentUsers: [signedInUser],
          loginUser: switchedUser,
        ),
        tracking,
      );
      addTearDown(container.dispose);
      await _waitForInitialAuth(container);

      await container
          .read(authNotifierProvider.notifier)
          .loginWithCode(phone: '13912345678', code: '123456');

      expect(tracking.terminationReasons, [
        SessionTerminationReason.accountSwitch,
      ]);
      expect(container.read(authNotifierProvider).valueOrNull, switchedUser);
      expect(
        container.read(sessionLifecycleProvider).snapshot.userId,
        'user-2',
      );
      expect(container.read(sessionLifecycleProvider).isActive, isTrue);
    },
  );
}

ProviderContainer _container(
  _FakeAuthRepository repository,
  _Tracking tracking,
) {
  final resources = TestResources();
  addTearDown(resources.dispose);
  return resources.providerContainer(
    overrides: [
      authRepositoryProvider.overrideWith((ref) => repository),
      userStorageNotifierProvider.overrideWith(
        () => _TrackingUserStorageNotifier(tracking),
      ),
      playerStateNotifierProvider.overrideWith(
        () => _TrackingPlayerNotifier(tracking),
      ),
      signalModeNotifierProvider.overrideWith(
        () => _TestSignalModeNotifier(tracking),
      ),
      backgroundDeviceControlProvider.overrideWith(
        () => _TestBackgroundDeviceControlNotifier(tracking),
      ),
      sessionShutdownCoordinatorProvider.overrideWith(
        (ref) => SessionShutdownCoordinator(
          lifecycle: ref.read(sessionLifecycleProvider),
          participants: [
            _TrackingSessionParticipant(
              tracking,
              ref.read(sessionLifecycleProvider),
            ),
          ],
        ),
      ),
    ],
  );
}

Future<void> _waitForInitialAuth(ProviderContainer container) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    if (!container.read(authNotifierProvider).isLoading) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('认证初始化未完成');
}

class _Tracking {
  final switchedUserIds = <String>[];
  int clearCalls = 0;
  int playerClearCalls = 0;
  int signalActivationCalls = 0;
  int backgroundActivationCalls = 0;
  int playerActivationCalls = 0;
  final terminationReasons = <SessionTerminationReason>[];
  final terminationStatuses = <SessionStatus>[];
  Completer<void>? _storageClearBlocker;
  Object? storageClearError;
  bool storageScopeUnavailable = false;
  final storageClearStarted = Completer<void>();

  void blockStorageClear() {
    _storageClearBlocker = Completer<void>();
  }

  void finishStorageClear() {
    _storageClearBlocker?.complete();
  }
}

class _TrackingSessionParticipant implements SessionParticipant {
  _TrackingSessionParticipant(this.tracking, this.lifecycle);

  final _Tracking tracking;
  final SessionLifecycle lifecycle;

  @override
  String get sessionParticipantName => 'tracking';

  @override
  Future<void> terminateSession(SessionTermination termination) async {
    tracking.terminationReasons.add(termination.reason);
    tracking.terminationStatuses.add(lifecycle.snapshot.status);
  }
}

class _TestSignalModeNotifier extends SignalModeNotifier {
  _TestSignalModeNotifier(this.tracking);

  final _Tracking tracking;

  @override
  SignalMode build() => SignalMode.off;

  @override
  void activateSessionOutput() {
    tracking.signalActivationCalls += 1;
    state = SignalMode.off;
  }
}

class _TestBackgroundDeviceControlNotifier
    extends BackgroundDeviceControlNotifier {
  _TestBackgroundDeviceControlNotifier(this.tracking);

  final _Tracking tracking;

  @override
  BackgroundDeviceControlUiState build() =>
      const BackgroundDeviceControlUiState();

  @override
  void activateSessionControl() {
    tracking.backgroundActivationCalls += 1;
    state = const BackgroundDeviceControlUiState();
  }
}

class _TrackingUserStorageNotifier extends UserStorageNotifier {
  _TrackingUserStorageNotifier(this.tracking);

  final _Tracking tracking;

  @override
  AsyncValue<UserStorageService> build() => const AsyncLoading();

  @override
  Future<void> switchUser(String userId, {bool force = false}) async {
    tracking.switchedUserIds.add(userId);
  }

  @override
  UserStorageClearTarget? captureClearTarget(
    SessionResourceContext resourceContext,
  ) {
    if (tracking.storageScopeUnavailable) return null;
    return UserStorageClearTarget(
      resourceContext: resourceContext,
      userRoot: 'test-user-root',
    );
  }

  @override
  Future<UserStorageClearResult> clearSessionScope(
    UserStorageClearTarget target, {
    bool deleteCurrentUserData = false,
  }) async {
    tracking.clearCalls += 1;
    tracking.storageClearStarted.complete();
    final blocker = tracking._storageClearBlocker;
    if (blocker != null) await blocker.future;
    if (tracking.storageClearError != null) throw tracking.storageClearError!;
    return UserStorageClearResult.cleared;
  }
}

class _TrackingPlayerNotifier extends PlayerStateNotifier {
  _TrackingPlayerNotifier(this.tracking);

  final _Tracking tracking;

  @override
  PlayerState build() => const PlayerState();

  @override
  Future<void> clearPlaylist() async {
    tracking.playerClearCalls += 1;
  }

  @override
  void activateSessionPlayback() {
    tracking.playerActivationCalls += 1;
    state = const PlayerState();
  }
}

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository({
    required List<User?> currentUsers,
    this.loginUser,
    this.loginToken,
    this.verificationResult = const VerificationResult(
      status: VerificationStatus.unverified,
    ),
    this.logoutError,
  }) : _currentUsers = currentUsers;

  final List<User?> _currentUsers;
  final User? loginUser;
  final String? loginToken;
  final VerificationResult verificationResult;
  final Object? logoutError;
  int logoutCalls = 0;
  int loginCalls = 0;

  @override
  Future<void> clearToken() async {}

  @override
  Future<User?> getCurrentUser() async {
    if (_currentUsers.length > 1) return _currentUsers.removeAt(0);
    return _currentUsers.isEmpty ? null : _currentUsers.single;
  }

  @override
  Future<String?> getToken() async => null;

  @override
  Future<User> loginWithCode({
    required String phone,
    required String code,
  }) async {
    loginCalls += 1;
    if (loginToken != null) await TokenStorage().saveToken(loginToken!);
    return loginUser ?? (throw StateError('missing login user'));
  }

  @override
  Future<User> loginWithPassword({
    required String phone,
    required String password,
  }) async => loginUser ?? (throw StateError('missing login user'));

  @override
  Future<void> logout({TokenClearTarget? credentials}) async {
    logoutCalls += 1;
    if (logoutError != null) throw logoutError!;
  }

  @override
  Future<User> register({
    required String phone,
    required String code,
    String? password,
  }) async => loginUser ?? (throw StateError('missing register user'));

  @override
  Future<void> saveToken(String token) async {}

  @override
  Future<void> sendVerificationCode(
    String phone, {
    bool isRegister = false,
  }) async {}

  @override
  Future<void> setupPassword({
    required String password,
    required CapturedAuthRequest request,
  }) async {}

  @override
  Future<VerificationResult> verifyIdentity({
    required String name,
    required String idNumber,
    required CapturedAuthRequest request,
  }) async => verificationResult;
}
