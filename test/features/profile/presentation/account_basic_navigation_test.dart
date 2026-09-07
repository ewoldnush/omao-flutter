import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_mode.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_provider.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_storage.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';
import 'package:omao_app/features/profile/presentation/screens/account_security_screen.dart';
import 'package:omao_app/features/profile/presentation/screens/profile_edit_screen.dart';
import 'package:omao_app/features/profile/presentation/screens/profile_screen.dart';

void main() {
  const rawPhone = '13812348000';
  const maskedPhone = '138****8000';
  const profile = Profile(
    userId: 'test-user',
    nickname: '小猫',
    phone: maskedPhone,
  );

  testWidgets('profile.account-security.renders-basic-account-entries', (
    tester,
  ) async {
    await tester.pumpWidget(_accountApp(profile));
    await tester.pumpAndSettle();

    expect(find.text('账号与安全'), findsOneWidget);
    expect(find.text('手机号'), findsOneWidget);
    expect(find.text(maskedPhone), findsOneWidget);
    expect(find.text(rawPhone), findsNothing);
    expect(find.text('修改密码'), findsOneWidget);
    expect(find.text('退出登录'), findsOneWidget);
    expect(find.text('注销账号'), findsOneWidget);
  });

  testWidgets(
    'profile.account-security.routes-to-password-and-deactivate-entries',
    (tester) async {
      final router = _accountRouter(profile);
      addTearDown(router.dispose);
      await tester.pumpWidget(_routerApp(router, profile));
      await tester.pumpAndSettle();

      await tester.tap(find.text('修改密码'));
      await tester.pumpAndSettle();
      expect(find.text('修改密码目标页'), findsOneWidget);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('账号与安全'), findsOneWidget);

      await tester.tap(find.text('注销账号'));
      await tester.pumpAndSettle();
      expect(find.text('注销账号目标页'), findsOneWidget);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('账号与安全'), findsOneWidget);
    },
  );

  testWidgets('profile.root.routes-to-account-security', (tester) async {
    final router = _profileRouter(profile);
    addTearDown(router.dispose);
    await tester.pumpWidget(_routerApp(router, profile));
    await tester.pumpAndSettle();

    await tester.tap(find.text('账号与安全'));
    await tester.pumpAndSettle();

    expect(find.text('账号与安全目标页'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('账号与安全'), findsOneWidget);
  });

  testWidgets('profile.edit.seeds-nickname-and-shows-avatar-entry', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: _profileOverrides(profile),
        child: const MaterialApp(home: ProfileEditScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('编辑头像'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '小猫',
    );
  });
}

Widget _accountApp(Profile profile) {
  return ProviderScope(
    overrides: _profileOverrides(profile),
    child: const MaterialApp(home: AccountSecurityScreen()),
  );
}

GoRouter _accountRouter(Profile _) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        name: RouteNames.accountSecurity,
        builder: (_, __) => const AccountSecurityScreen(),
      ),
      GoRoute(
        path: '/change-password',
        name: RouteNames.changePassword,
        builder: (_, __) => const Scaffold(body: Text('修改密码目标页')),
      ),
      GoRoute(
        path: '/deactivate',
        name: RouteNames.deactivateAccount,
        builder: (_, __) => const Scaffold(body: Text('注销账号目标页')),
      ),
    ],
  );
}

GoRouter _profileRouter(Profile _) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => const Scaffold(body: ProfileScreen()),
      ),
      GoRoute(
        path: '/account-security',
        name: RouteNames.accountSecurity,
        builder: (_, __) => const Scaffold(body: Text('账号与安全目标页')),
      ),
    ],
  );
}

Widget _routerApp(GoRouter router, Profile profile) {
  return ProviderScope(
    overrides: _profileOverrides(profile),
    child: MaterialApp.router(routerConfig: router),
  );
}

List<Override> _profileOverrides(Profile profile) {
  return [
    profileNotifierProvider.overrideWith(() => _FixedProfileNotifier(profile)),
    installedAppVersionProvider.overrideWith(
      (ref) async => const AppVersion(version: '1.0.0'),
    ),
    appAppearanceStorageProvider.overrideWith(
      (ref) => _MemoryAppearanceStorage(),
    ),
  ];
}

class _FixedProfileNotifier extends ProfileNotifier {
  _FixedProfileNotifier(this.profile);

  final Profile profile;

  @override
  Future<Profile> build() async => profile;
}

class _MemoryAppearanceStorage extends AppAppearanceStorage {
  @override
  Future<AppAppearanceMode> load() async => AppAppearanceMode.light;

  @override
  Future<void> save(AppAppearanceMode mode) async {}
}
