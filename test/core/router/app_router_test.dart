import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/app_router.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';

void main() {
  testWidgets('core.router.unauthenticated.redirects-to-login', (tester) async {
    final harness = _RouterHarness(user: null);
    await tester.pumpWidget(harness.widget);

    harness.router.go('/resonance');
    await tester.pump();

    expect(
      harness.router.routerDelegate.currentConfiguration.uri.path,
      '/login',
    );
    await _disposeHarness(tester, harness);
  });

  testWidgets('core.router.authenticated.leaves-auth-flow-for-home', (
    tester,
  ) async {
    final harness = _RouterHarness(
      user: const User(id: '7', phone: '13800138000'),
    );
    await tester.pumpWidget(harness.widget);

    harness.router.go('/login');
    await tester.pump();

    expect(harness.router.routerDelegate.currentConfiguration.uri.path, '/');
    await _disposeHarness(tester, harness);
  });

  testWidgets('core.router.auth-exception.allows-register-and-legal-pages', (
    tester,
  ) async {
    final harness = _RouterHarness(user: null);
    await tester.pumpWidget(harness.widget);

    harness.router.go('/register');
    await tester.pump();

    expect(
      harness.router.routerDelegate.currentConfiguration.uri.path,
      '/register',
    );

    harness.router.go('/profile/privacy-policy');
    await tester.pump();

    expect(
      harness.router.routerDelegate.currentConfiguration.uri.path,
      '/profile/privacy-policy',
    );
    await _disposeHarness(tester, harness);
  });

  testWidgets('core.router.unknown-in-app.retains-current-route', (
    tester,
  ) async {
    final harness = _RouterHarness(
      user: const User(id: '7', phone: '13800138000'),
    );
    await tester.pumpWidget(harness.widget);

    harness.router.go('/');
    await tester.pump();
    expect(harness.router.routerDelegate.currentConfiguration.uri.path, '/');

    harness.router.go('/unknown-route');
    await tester.pump();

    expect(harness.router.routerDelegate.currentConfiguration.uri.path, '/');
    await _disposeHarness(tester, harness);
  });
}

class _RouterHarness {
  _RouterHarness({required User? user}) {
    container = ProviderContainer(
      overrides: [
        authNotifierProvider.overrideWith(() => _FixedAuthNotifier(user)),
      ],
    );
    container.listen<GoRouter>(appRouterProvider, (_, __) {});
    router = container.read(appRouterProvider);
  }

  late final ProviderContainer container;
  late final GoRouter router;

  Widget get widget => UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(routerConfig: router),
  );

  void dispose() {
    router.dispose();
    container.dispose();
  }
}

Future<void> _disposeHarness(
  WidgetTester tester,
  _RouterHarness harness,
) async {
  await tester.pumpWidget(const SizedBox());
  harness.dispose();
  await tester.pump();
}

class _FixedAuthNotifier extends AuthNotifier {
  _FixedAuthNotifier(this._user);

  final User? _user;

  @override
  AsyncValue<User?> build() => AsyncData(_user);
}
