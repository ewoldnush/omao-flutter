import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';
import 'package:omao_app/features/profile/presentation/screens/account_security_screen.dart';

void main() {
  testWidgets('account.logout.cancellation-does-not-log-out', (tester) async {
    var logoutCalls = 0;
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileNotifierProvider.overrideWith(_ProfileNotifier.new),
          authNotifierProvider.overrideWith(
            () => _TrackingAuthNotifier(() => logoutCalls += 1),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    expect(find.text('确定要退出登录吗？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(logoutCalls, 0);
    expect(find.text('账号与安全'), findsOneWidget);
  });

  testWidgets('account.logout.confirmation-logs-out-and-routes-to-login', (
    tester,
  ) async {
    var logoutCalls = 0;
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileNotifierProvider.overrideWith(_ProfileNotifier.new),
          authNotifierProvider.overrideWith(
            () => _TrackingAuthNotifier(() => logoutCalls += 1),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(logoutCalls, 1);
    expect(find.text('登录目标页'), findsOneWidget);
  });
}

GoRouter _router() => GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(path: '/', builder: (_, __) => const AccountSecurityScreen()),
    GoRoute(
      path: '/login',
      name: RouteNames.login,
      builder: (_, __) => const Scaffold(body: Text('登录目标页')),
    ),
  ],
);

class _ProfileNotifier extends ProfileNotifier {
  @override
  Future<Profile> build() async =>
      const Profile(userId: 'user-1', phone: '138****5678');
}

class _TrackingAuthNotifier extends AuthNotifier {
  _TrackingAuthNotifier(this.onLogout);

  final VoidCallback onLogout;

  @override
  AsyncValue<User?> build() =>
      const AsyncData(User(id: 'user-1', phone: '13812345678'));

  @override
  Future<void> logout({bool purgeLocalData = false}) async => onLogout();
}
