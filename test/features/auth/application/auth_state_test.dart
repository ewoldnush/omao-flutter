import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_result.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';
import 'package:omao_app/features/auth/domain/repositories/auth_repository.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const signedInUser = User(
    id: 'user-1',
    phone: '13812345678',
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

  test('auth.identity-verification.provider-updates-state', () async {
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
  });
}

ProviderContainer _container(
  _FakeAuthRepository repository,
  _Tracking tracking,
) {
  return ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWith((ref) => repository),
      userStorageNotifierProvider.overrideWith(
        () => _TrackingUserStorageNotifier(tracking),
      ),
      playerStateNotifierProvider.overrideWith(
        () => _TrackingPlayerNotifier(tracking),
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
  Future<void> clear({bool deleteCurrentUserData = false}) async {
    tracking.clearCalls += 1;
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
}

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository({
    required List<User?> currentUsers,
    this.loginUser,
    this.verificationResult = const VerificationResult(
      status: VerificationStatus.unverified,
    ),
    this.logoutError,
  }) : _currentUsers = currentUsers;

  final List<User?> _currentUsers;
  final User? loginUser;
  final VerificationResult verificationResult;
  final Object? logoutError;
  int logoutCalls = 0;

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
  }) async => loginUser ?? (throw StateError('missing login user'));

  @override
  Future<User> loginWithPassword({
    required String phone,
    required String password,
  }) async => loginUser ?? (throw StateError('missing login user'));

  @override
  Future<void> logout() async {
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
  Future<void> setupPassword({required String password}) async {}

  @override
  Future<VerificationResult> verifyIdentity({
    required String name,
    required String idNumber,
  }) async => verificationResult;
}
