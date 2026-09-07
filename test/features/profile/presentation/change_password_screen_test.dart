import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/presentation/screens/change_password_screen.dart';

import '../../../support/fake_profile_repository.dart';

void main() {
  testWidgets('account.password.routes-to-change-methods', (tester) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, __) => const ChangePasswordScreen()),
        GoRoute(
          path: '/code',
          name: RouteNames.changePasswordCode,
          builder: (_, __) => const Scaffold(body: Text('验证码修改目标页')),
        ),
        GoRoute(
          path: '/original',
          name: RouteNames.originalPasswordChange,
          builder: (_, __) => const Scaffold(body: Text('原密码修改目标页')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    await tester.tap(find.text('验证码修改'));
    await tester.pumpAndSettle();
    expect(find.text('验证码修改目标页'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('原密码修改'));
    await tester.pumpAndSettle();
    expect(find.text('原密码修改目标页'), findsOneWidget);
  });

  testWidgets('account.password.original.validation-rejects-mismatch', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      _app(
        FakeProfileRepository(onChangePassword: (_, __) async => calls += 1),
        const OriginalPasswordScreen(),
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'old-password');
    await tester.enterText(fields.at(1), 'new-password');
    await tester.enterText(fields.at(2), 'different-password');
    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(calls, 0);
    expect(find.text('两次输入的密码不一致'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });
}

Widget _app(FakeProfileRepository repository, Widget home) {
  return ProviderScope(
    overrides: [profileRepositoryProvider.overrideWith((ref) => repository)],
    child: MaterialApp(home: home),
  );
}
