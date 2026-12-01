import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/app_router.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/presentation/models/controller_editor_route_context.dart';
import 'package:omao_app/features/controller/presentation/screens/edit_waveforms_main_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/new_waveform_screen.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';

import '../../support/test_app_harness.dart';

void main() {
  testWidgets('controller.editor.mio-routes.allow-vibration-scope', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = _RouterHarness(
      user: const User(id: '7', phone: '13800138000'),
      overrides: [
        deviceContextProvider('mio').overrideWith(
          (ref) async => DeviceContextAvailable(
            logicalDeviceId: 'mio',
            product: OmaoProductId.omaoMio,
            capability: DeviceCapability.create(
              supportedChannels: const [WaveformChannel.vibration],
              version: 1,
            ),
            capabilitySource: DeviceCapabilitySource.confirmedConnection,
          ),
        ),
      ],
    );
    await tester.pumpWidget(harness.widget);
    const device = ControllerEditorRouteContext(
      logicalDeviceId: 'mio',
      scope: ConfigurationScope.omaoMio,
      channel: WaveformChannel.vibration,
    );
    harness.router.goNamed(RouteNames.editWaveformsMain, extra: device);
    await tester.pumpAndSettle();
    expect(find.byType(EditWaveformsMainScreen), findsOneWidget);
    harness.router.goNamed(
      RouteNames.newWaveform,
      extra: {'channel': WaveformChannel.vibration, 'deviceContext': device},
    );
    await tester.pumpAndSettle();
    expect(find.byType(NewWaveformScreen), findsOneWidget);
    await harness.dispose(tester);
  });

  testWidgets('controller.editor.mio-offline-route-preserves-mio-scope', (
    tester,
  ) async {
    final harness = _RouterHarness(
      user: const User(id: '7', phone: '13800138000'),
    );
    await tester.pumpWidget(harness.widget);

    const context = ControllerEditorRouteContext(
      scope: ConfigurationScope.omaoMio,
      channel: WaveformChannel.vibration,
    );
    harness.router.goNamed(RouteNames.editWaveformsMain, extra: context);
    await tester.pumpAndSettle();

    // The scope survives without a currently connected Device runtime entry;
    // only device-context revalidation is skipped in this offline case.
    final editor = tester.widget<EditWaveformsMainScreen>(
      find.byType(EditWaveformsMainScreen),
    );
    expect(editor.routeContext?.scope, ConfigurationScope.omaoMio);
    expect(editor.routeContext?.logicalDeviceId, isNull);
    await harness.dispose(tester);
  });

  testWidgets('core.router.unauthenticated.redirects-to-login', (tester) async {
    final harness = _RouterHarness(user: null);
    await tester.pumpWidget(harness.widget);

    harness.router.go('/resonance');
    await tester.pump();

    expect(
      harness.router.routerDelegate.currentConfiguration.uri.path,
      '/login',
    );
    await harness.dispose(tester);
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
    await harness.dispose(tester);
  });

  testWidgets('core.router.exploration.opens-for-authenticated-user', (
    tester,
  ) async {
    final harness = _RouterHarness(
      user: const User(id: '7', phone: '13800138000'),
    );
    await tester.pumpWidget(harness.widget);

    harness.router.go('/exploration');
    await tester.pump();

    expect(
      harness.router.routerDelegate.currentConfiguration.uri.path,
      '/exploration',
    );
    await harness.dispose(tester);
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
    await harness.dispose(tester);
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
    await harness.dispose(tester);
  });
}

class _RouterHarness {
  _RouterHarness({required User? user, List<Override> overrides = const []}) {
    app = TestAppHarness(
      overrides: [
        authNotifierProvider.overrideWith(() => _FixedAuthNotifier(user)),
        ...overrides,
      ],
    );
    container = app.container;
    container.listen<GoRouter>(appRouterProvider, (_, __) {});
    router = container.read(appRouterProvider);
  }

  late final TestAppHarness app;
  late final ProviderContainer container;
  late final GoRouter router;

  Widget get widget => app.router(router);

  Future<void> dispose(WidgetTester tester) => app.dispose(tester);
}

class _FixedAuthNotifier extends AuthNotifier {
  _FixedAuthNotifier(this._user);

  final User? _user;

  @override
  AsyncValue<User?> build() => AsyncData(_user);
}
