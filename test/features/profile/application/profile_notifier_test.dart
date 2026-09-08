import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';

import '../../../support/fake_profile_repository.dart';

void main() {
  const initialProfile = Profile(userId: 'user-1', nickname: '旧昵称');

  test(
    'account.profile.notifier.nickname-updates-profile-and-auth-state',
    () async {
      String? submittedNickname;
      final container = ProviderContainer(
        overrides: [
          authNotifierProvider.overrideWith(_SignedInAuthNotifier.new),
          profileRepositoryProvider.overrideWith(
            (ref) => FakeProfileRepository(
              profile: initialProfile,
              onUpdateNickname:
                  (nickname) async => submittedNickname = nickname,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(profileNotifierProvider.future);
      await container
          .read(profileNotifierProvider.notifier)
          .updateNickname('  新昵称  ');

      expect(submittedNickname, '新昵称');
      expect(container.read(profileNotifierProvider).value?.nickname, '新昵称');
      expect(container.read(authNotifierProvider).value?.nickname, '新昵称');
    },
  );

  test(
    'account.profile.notifier.nickname-restores-previous-value-on-failure',
    () async {
      final container = ProviderContainer(
        overrides: [
          authNotifierProvider.overrideWith(_SignedInAuthNotifier.new),
          profileRepositoryProvider.overrideWith(
            (ref) => FakeProfileRepository(
              profile: initialProfile,
              onUpdateNickname: (_) async => throw StateError('network failed'),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(profileNotifierProvider.future);
      await expectLater(
        container.read(profileNotifierProvider.notifier).updateNickname('新昵称'),
        throwsStateError,
      );

      expect(container.read(profileNotifierProvider).value?.nickname, '旧昵称');
      expect(container.read(authNotifierProvider).value?.nickname, '旧昵称');
    },
  );
}

class _SignedInAuthNotifier extends AuthNotifier {
  @override
  AsyncValue<User?> build() => const AsyncData(
    User(id: 'user-1', phone: '13812345678', nickname: '旧昵称'),
  );
}
