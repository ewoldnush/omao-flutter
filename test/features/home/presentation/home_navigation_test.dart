import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';
import 'package:omao_app/features/device/application/providers/device_history_providers.dart';
import 'package:omao_app/features/home/presentation/screens/sensory_exploration_screen.dart';
import 'package:omao_app/features/home/presentation/widgets/home_page.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';

import '../../../support/test_app_harness.dart';

void main() {
  testWidgets('home.menu.renders-two-top-level-entries', (tester) async {
    await _pumpRouter(
      tester,
      initialLocation: '/',
      overrides: [
        profileNotifierProvider.overrideWith(_FixedProfileNotifier.new),
      ],
    );

    expect(find.bySemanticsIdentifier('home.menu.controller'), findsOneWidget);
    expect(find.bySemanticsIdentifier('home.menu.exploration'), findsOneWidget);
    expect(find.text('沉浸播放'), findsNothing);
    expect(find.text('自由控制'), findsNothing);
    expect(find.text('剧情体验'), findsNothing);
  });

  testWidgets('home.controller.opens-controller', (tester) async {
    await _pumpRouter(
      tester,
      initialLocation: '/',
      overrides: [
        profileNotifierProvider.overrideWith(_FixedProfileNotifier.new),
      ],
    );

    await tester.tap(find.bySemanticsIdentifier('home.menu.controller'));
    await tester.pumpAndSettle();

    expect(find.text('controller-target'), findsOneWidget);
  });

  testWidgets('home.exploration.opens-exploration', (tester) async {
    await _pumpRouter(
      tester,
      initialLocation: '/',
      overrides: [
        profileNotifierProvider.overrideWith(_FixedProfileNotifier.new),
      ],
    );

    await tester.tap(find.bySemanticsIdentifier('home.menu.exploration'));
    await tester.pumpAndSettle();

    expect(find.byType(SensoryExplorationScreen), findsOneWidget);
  });

  testWidgets('exploration.menu.renders-two-child-entries', (tester) async {
    await _pumpRouter(tester, initialLocation: '/exploration');

    expect(
      find.bySemanticsIdentifier('exploration.menu.resonance'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('exploration.menu.linked-audio-demo'),
      findsOneWidget,
    );
  });

  testWidgets('exploration.resonance.opens-resonance', (tester) async {
    await _pumpRouter(tester, initialLocation: '/exploration');

    await tester.tap(find.bySemanticsIdentifier('exploration.menu.resonance'));
    await tester.pumpAndSettle();

    expect(find.text('resonance-target'), findsOneWidget);
  });

  testWidgets('exploration.linked-audio-demo.opens-story', (tester) async {
    await _pumpRouter(
      tester,
      initialLocation: '/exploration',
      overrides: [
        authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
      ],
    );

    await tester.tap(
      find.bySemanticsIdentifier('exploration.menu.linked-audio-demo'),
    );
    await tester.pumpAndSettle();

    expect(find.text('story-target'), findsOneWidget);
  });
}

Future<void> _pumpRouter(
  WidgetTester tester, {
  required String initialLocation,
  List<Override> overrides = const [],
}) async {
  final harness = TestAppHarness(overrides: overrides);
  final router = _router(initialLocation: initialLocation);
  addTearDown(() => harness.dispose(tester));

  await tester.pumpWidget(harness.router(router));
  await tester.pumpAndSettle();
}

GoRouter _router({required String initialLocation}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(path: '/', builder: (_, _) => const HomePage()),
      GoRoute(
        path: '/exploration',
        name: RouteNames.sensoryExploration,
        builder: (_, _) => const SensoryExplorationScreen(),
      ),
      GoRoute(
        path: '/controller',
        name: RouteNames.controller,
        builder:
            (_, _) =>
                const Scaffold(body: Center(child: Text('controller-target'))),
      ),
      GoRoute(
        path: '/resonance',
        name: RouteNames.resonance,
        builder:
            (_, _) =>
                const Scaffold(body: Center(child: Text('resonance-target'))),
      ),
      GoRoute(
        path: '/story',
        name: RouteNames.story,
        builder:
            (_, _) => const Scaffold(body: Center(child: Text('story-target'))),
      ),
      GoRoute(
        path: '/profile/edit',
        name: RouteNames.profileEdit,
        builder: (_, _) => const SizedBox.shrink(),
      ),
    ],
  );
}

class _FixedProfileNotifier extends ProfileNotifier {
  @override
  Future<Profile> build() async => const Profile(userId: 'test-user');
}

class _VerifiedAuthNotifier extends AuthNotifier {
  static const _user = User(
    id: 'test-user',
    phone: '13800138000',
    verificationStatus: VerificationStatus.verified,
  );

  @override
  AsyncValue<User?> build() => const AsyncData(_user);

  @override
  Future<User?> refreshCurrentUser({
    bool preserveVerifiedOnStaleResponse = true,
  }) async => _user;
}
