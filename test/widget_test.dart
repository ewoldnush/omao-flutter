import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app_harness.dart';

void main() {
  testWidgets('support.app-harness.smoke-mounts-minimal-app', (tester) async {
    final app = TestAppHarness();
    addTearDown(app.dispose);

    await tester.pumpWidget(
      app.material(
        home: const Scaffold(body: Center(child: Text('OMAO test app'))),
      ),
    );

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.text('OMAO test app'), findsOneWidget);
  });
}
