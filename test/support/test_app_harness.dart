import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'test_resources.dart';

/// Shared host for widget tests using a Riverpod container.
class TestAppHarness {
  TestAppHarness({List<Override> overrides = const []})
    : resources = TestResources() {
    container = resources.providerContainer(overrides: overrides);
  }

  final TestResources resources;
  late final ProviderContainer container;

  Widget material({required Widget home, ThemeData? theme}) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: theme, home: home),
    );
  }

  Widget router(GoRouter router, {ThemeData? theme}) {
    resources.own(router, (router) => router.dispose());
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: theme, routerConfig: router),
    );
  }

  Future<void> dispose([WidgetTester? tester]) async {
    if (tester != null) await tester.pumpWidget(const SizedBox.shrink());
    await resources.dispose();
  }
}
