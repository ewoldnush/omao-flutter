import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_user_storage.dart';
import 'test_app_harness.dart';
import 'test_resources.dart';

void main() {
  late bool previousMultipleDatabaseWarningSetting;

  setUp(() {
    previousMultipleDatabaseWarningSetting =
        driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  tearDown(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases =
        previousMultipleDatabaseWarningSetting;
  });

  test('support.resources.releases-owned-resources-in-reverse-order', () async {
    final resources = TestResources();
    final calls = <String>[];
    resources.addCleanup(() => calls.add('first'));
    resources.addCleanup(() => calls.add('second'));

    await resources.dispose();
    await resources.dispose();

    expect(calls, ['second', 'first']);
  });

  test('support.fake-storage.isolates-user-directories', () async {
    final storage = await FakeUserStorage.create();
    addTearDown(storage.dispose);

    final first = await storage.open('first');
    final second = await storage.open('second');

    expect(first.userRoot, isNot(second.userRoot));
    expect(await first.db.select(first.db.userPreferences).get(), isEmpty);
    expect(await second.db.select(second.db.userPreferences).get(), isEmpty);
  });

  testWidgets('support.app-harness.mounts-and-unmounts-a-widget', (tester) async {
    final harness = TestAppHarness();
    addTearDown(harness.dispose);

    await tester.pumpWidget(harness.material(home: const Text('测试应用')));
    expect(find.text('测试应用'), findsOneWidget);

    await harness.dispose(tester);
    expect(find.text('测试应用'), findsNothing);
  });
}
