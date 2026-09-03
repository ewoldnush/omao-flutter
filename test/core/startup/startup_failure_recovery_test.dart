import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/presentation/screens/startup_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('core.startup.unity-prewarm.degrades-silently', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.omao/native'), (
          call,
        ) async {
          if (call.method == 'initUnityEngine') {
            throw PlatformException(code: 'init-failed');
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.omao/native'),
            null,
          );
    });

    final router = GoRouter(
      initialLocation: '/startup',
      routes: [
        GoRoute(
          path: '/startup',
          name: RouteNames.startup,
          builder: (_, __) => const StartupScreen(),
        ),
        GoRoute(
          path: '/login',
          name: RouteNames.login,
          builder: (_, __) => const Scaffold(body: Text('登录页')),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authNotifierProvider.overrideWith(() => _LoggedOutAuthNotifier()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pump();

    expect(router.routerDelegate.currentConfiguration.uri.path, '/login');
    expect(find.text('重试'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    router.dispose();
    await tester.pump();
  });
}

class _LoggedOutAuthNotifier extends AuthNotifier {
  @override
  AsyncValue<User?> build() => const AsyncData(null);
}
