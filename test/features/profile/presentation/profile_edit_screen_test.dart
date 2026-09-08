import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';
import 'package:omao_app/features/profile/presentation/screens/profile_edit_screen.dart';

import '../../../support/fake_profile_repository.dart';

void main() {
  testWidgets(
    'account.profile-edit.prefills-nickname-and-opens-avatar-choices',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileNotifierProvider.overrideWith(_FixedProfileNotifier.new),
          ],
          child: const MaterialApp(home: ProfileEditScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '小猫',
      );
      await tester.tap(find.text('编辑头像'));
      await tester.pumpAndSettle();

      expect(find.text('相册'), findsOneWidget);
      expect(find.text('相机'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
    },
  );

  testWidgets('account.profile-edit.trims-nickname-before-saving', (
    tester,
  ) async {
    String? submittedNickname;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authNotifierProvider.overrideWith(_SignedInAuthNotifier.new),
          profileRepositoryProvider.overrideWith(
            (ref) => FakeProfileRepository(
              profile: const Profile(userId: 'user-1', nickname: '小猫'),
              onUpdateNickname:
                  (nickname) async => submittedNickname = nickname,
            ),
          ),
        ],
        child: const MaterialApp(home: ProfileEditScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '  新昵称  ');
    await tester.tap(find.text('保存'));
    await tester.pump();

    expect(submittedNickname, '新昵称');
  });
}

class _FixedProfileNotifier extends ProfileNotifier {
  @override
  Future<Profile> build() async =>
      const Profile(userId: 'user-1', nickname: '小猫');
}

class _SignedInAuthNotifier extends AuthNotifier {
  @override
  AsyncValue<User?> build() =>
      const AsyncData(User(id: 'user-1', phone: '13812345678', nickname: '小猫'));
}
