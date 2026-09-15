import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/startup/startup_bootstrap.dart';

void main() {
  test(
    'core.startup.failure.retries-do-not-repeat-unity-initialization',
    () async {
      var calls = 0;
      final completion = Completer<void>();
      final bootstrap = StartupBootstrap(
        prepareUnity: () {
          calls++;
          return completion.future;
        },
      );

      final first = bootstrap.prepareUnityOnce();
      final repeated = bootstrap.prepareUnityOnce();
      expect(calls, 1);

      completion.complete();
      await Future.wait([first, repeated]);
      await bootstrap.prepareUnityOnce();

      expect(calls, 1);
    },
  );

  test('core.startup.failure.unity-init-error-degrades-once', () async {
    var calls = 0;
    final bootstrap = StartupBootstrap(
      prepareUnity: () async {
        calls++;
        throw StateError('native init failed');
      },
    );

    await bootstrap.prepareUnityOnce();
    await bootstrap.prepareUnityOnce();

    expect(calls, 1);
  });
}
