import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';

void main() {
  test('story.control.acquire.enters-exclusive-story-mode', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var enterCalls = 0;
    var exitCalls = 0;
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () => enterCalls++,
      exitStoryControl: () => exitCalls++,
    );
    addTearDown(() async {
      await coordinator.dispose();
      lifecycle.dispose();
    });

    final lease = await coordinator.acquire();
    final duplicate = await coordinator.acquire();

    expect(lease, isNotNull);
    expect(lease?.phase, StoryControlPhase.entering);
    expect(duplicate?.token, lease?.token);
    expect(enterCalls, 1);
    expect(exitCalls, 0);
  });

  test('story.control.acquire.rejects-without-active-session', () async {
    final lifecycle = SessionLifecycle();
    var enterCalls = 0;
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () => enterCalls++,
      exitStoryControl: () {},
    );
    addTearDown(() async {
      await coordinator.dispose();
      lifecycle.dispose();
    });

    expect(await coordinator.acquire(), isNull);
    expect(enterCalls, 0);
  });

  test('story.control.acquire.concurrent-reuses-single-lease', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final entered = Completer<void>();
    var enterCalls = 0;
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {
        enterCalls++;
        return entered.future;
      },
      exitStoryControl: () {},
    );
    addTearDown(() async {
      await coordinator.dispose();
      lifecycle.dispose();
    });

    final firstAcquire = coordinator.acquire();
    await Future<void>.delayed(Duration.zero);
    final secondAcquire = coordinator.acquire();

    expect(enterCalls, 1);
    entered.complete();
    final leases = await Future.wait([firstAcquire, secondAcquire]);
    expect(leases[0], isNotNull);
    expect(leases[1]?.token, leases[0]?.token);
    expect(enterCalls, 1);
  });

  test('story.control.visible.marking-preserves-current-token', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final lease = await harness.coordinator.acquire();

    expect(await harness.coordinator.markUnityShown(lease!.token), isTrue);
    expect(harness.coordinator.currentLease?.phase, StoryControlPhase.active);
    expect(await harness.coordinator.markUnityShown(lease.token + 1), isFalse);
  });

  test(
    'story.control.release.matching-token-exits-exclusive-story-mode',
    () async {
      final harness = _Harness();
      addTearDown(harness.dispose);
      final lease = await harness.coordinator.acquire();

      expect(
        await harness.coordinator.release(lease!.token, reason: 'flutter-exit'),
        isTrue,
      );
      expect(harness.coordinator.currentLease, isNull);
      expect(harness.exitCalls, 1);
    },
  );

  test('story.control.release.stale-token-cannot-release-new-visit', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final first = await harness.coordinator.acquire();
    await harness.coordinator.release(first!.token, reason: 'first-exit');
    final second = await harness.coordinator.acquire();

    expect(
      await harness.coordinator.release(
        first.token,
        reason: 'late-request-exit',
      ),
      isFalse,
    );
    expect(harness.coordinator.currentLease?.token, second?.token);
    expect(harness.exitCalls, 1);
  });

  test(
    'story.control.request-exit.releases-current-lease-idempotently',
    () async {
      final harness = _Harness();
      addTearDown(harness.dispose);
      await harness.coordinator.acquire();

      expect(
        await harness.coordinator.releaseCurrent(reason: 'request-exit'),
        isTrue,
      );
      expect(
        await harness.coordinator.releaseCurrent(
          reason: 'duplicate-request-exit',
        ),
        isFalse,
      );
      expect(harness.exitCalls, 1);
    },
  );

  test('story.control.release.entering-eventually-releases', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final entered = Completer<void>();
    var exitCalls = 0;
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () => entered.future,
      exitStoryControl: () => exitCalls++,
    );
    addTearDown(() async {
      await coordinator.dispose();
      lifecycle.dispose();
    });

    final acquire = coordinator.acquire();
    await Future<void>.delayed(Duration.zero);
    final exit = coordinator.releaseCurrent(
      reason: 'flutter-exit-during-enter',
    );
    entered.complete();

    expect((await acquire)?.phase, StoryControlPhase.entering);
    expect(await exit, isTrue);
    expect(coordinator.currentLease, isNull);
    expect(exitCalls, 1);
  });

  test('story.control.enter.failure-clears-lease-and-recovers', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var shouldFail = true;
    var enterCalls = 0;
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {
        enterCalls++;
        if (shouldFail) throw StateError('enter failed');
      },
      exitStoryControl: () {},
    );
    addTearDown(() async {
      await coordinator.dispose();
      lifecycle.dispose();
    });

    await expectLater(coordinator.acquire(), throwsStateError);
    expect(coordinator.currentLease, isNull);

    shouldFail = false;
    final lease = await coordinator.acquire();
    expect(lease, isNotNull);
    expect(enterCalls, 2);
  });

  test('story.control.exit.failure-clears-lease-and-recovers', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var shouldFail = true;
    var exitCalls = 0;
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {
        exitCalls++;
        if (shouldFail) throw StateError('exit failed');
      },
    );
    addTearDown(() async {
      await coordinator.dispose();
      lifecycle.dispose();
    });

    final first = await coordinator.acquire();
    await expectLater(
      coordinator.release(first!.token, reason: 'failing-exit'),
      throwsStateError,
    );
    expect(coordinator.currentLease, isNull);

    shouldFail = false;
    final second = await coordinator.acquire();
    expect(second, isNotNull);
    expect(
      await coordinator.release(second!.token, reason: 'recovered-exit'),
      isTrue,
    );
    expect(exitCalls, 2);
  });

  test(
    'story.control.session-termination.releases-only-old-generation',
    () async {
      final harness = _Harness();
      addTearDown(harness.dispose);
      final lease = await harness.coordinator.acquire();

      expect(
        await harness.coordinator.forceReleaseForSessionTermination(
          invalidatedSessionGeneration: lease!.sessionGeneration + 1,
        ),
        isFalse,
      );
      expect(harness.coordinator.currentLease?.token, lease.token);

      expect(
        await harness.coordinator.forceReleaseForSessionTermination(
          invalidatedSessionGeneration: lease.sessionGeneration,
        ),
        isTrue,
      );
      expect(harness.exitCalls, 1);
    },
  );

  test(
    'story.control.session-termination.auto-releases-active-lease',
    () async {
      final harness = _Harness();
      addTearDown(harness.dispose);
      await harness.coordinator.acquire();

      final termination = harness.lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      await Future<void>.delayed(Duration.zero);
      harness.lifecycle.completeTermination(termination);

      expect(harness.coordinator.currentLease, isNull);
      expect(harness.exitCalls, 1);
    },
  );

  test(
    'story.control.session-termination-during-entering-releases-output',
    () async {
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final entered = Completer<void>();
      var exitCalls = 0;
      final coordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: lifecycle,
        enterStoryControl: () => entered.future,
        exitStoryControl: () => exitCalls++,
      );
      addTearDown(() async {
        await coordinator.dispose();
        lifecycle.dispose();
      });

      final acquire = coordinator.acquire();
      await Future<void>.delayed(Duration.zero);
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      entered.complete();

      expect(await acquire, isNull);
      await Future<void>.delayed(Duration.zero);
      lifecycle.completeTermination(termination);
      expect(coordinator.currentLease, isNull);
      expect(exitCalls, 1);
    },
  );

  test('story.control.dispose.detaches-session-listener', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var exitCalls = 0;
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () => exitCalls++,
    );
    addTearDown(lifecycle.dispose);

    await coordinator.acquire();
    await coordinator.dispose();
    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    await Future<void>.delayed(Duration.zero);
    lifecycle.completeTermination(termination);

    expect(exitCalls, 0);
  });
}

class _Harness {
  _Harness() : lifecycle = SessionLifecycle() {
    lifecycle.beginSession('story-user');
    coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () => enterCalls++,
      exitStoryControl: () => exitCalls++,
    );
  }

  final SessionLifecycle lifecycle;
  late final StoryControlLeaseCoordinator coordinator;
  var enterCalls = 0;
  var exitCalls = 0;

  Future<void> dispose() async {
    await coordinator.dispose();
    lifecycle.dispose();
  }
}
