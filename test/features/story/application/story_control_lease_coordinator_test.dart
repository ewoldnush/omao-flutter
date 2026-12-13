import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';

void main() {
  test('story.control.admission.query-precedes-lease-and-cancelled-account-cannot-begin', () async {
    final lifecycle = SessionLifecycle()..beginSession('first');
    final query = Completer<UnityHostAdmissionEvidence>();
    var registered = 0;
    var reserved = 0;
    final coordinator = StoryControlLeaseCoordinator(sessionLifecycle: lifecycle,
      queryHostAdmission: () => query.future,
      reserveTerminal: () { reserved++; return true; },
      onLeaseRegisteredWithAdmission: (_, __) { registered++; },
      enterStoryControl: () {}, exitStoryControl: () {});
    final attempt = coordinator.acquire(reuseExisting: false);
    expect(coordinator.currentLease, isNull);
    expect(reserved, 0);
    final termination = lifecycle.beginTermination(SessionTerminationReason.accountSwitch);
    lifecycle.completeTermination(termination);
    lifecycle.beginSession('second');
    query.complete(const UnityHostAdmissionEvidence(nativeIncarnation: 'old', admissionRevision: 1));
    expect(await attempt, isNull);
    expect(coordinator.currentLease, isNull);
    expect(reserved, 0);
    expect(registered, 0);
    await coordinator.dispose(); lifecycle.dispose();
  });

  test('story.control.admission.busy-rejects-before-query', () async {
    final lifecycle = SessionLifecycle()..beginSession('first');
    var calls = 0;
    final coordinator = StoryControlLeaseCoordinator(sessionLifecycle: lifecycle,
      sceneRegistrationBusy: () => true,
      queryHostAdmission: () async { calls++; return const UnityHostAdmissionEvidence(
        nativeIncarnation: 'registry', admissionRevision: 1); },
      enterStoryControl: () {}, exitStoryControl: () {});
    await expectLater(coordinator.queryAdmission(), throwsStateError);
    expect(calls, 0);
    expect(coordinator.currentLease, isNull);
    await coordinator.dispose(); lifecycle.dispose();
  });

  test('story.control.admission.preserves-evidence-through-lease-registration', () async {
    final lifecycle = SessionLifecycle()..beginSession('first');
    final query = Completer<UnityHostAdmissionEvidence>();
    final calls = <String>[];
    UnityHostAdmissionEvidence? received;
    final coordinator = StoryControlLeaseCoordinator(sessionLifecycle: lifecycle,
      queryHostAdmission: () { calls.add('query'); return query.future; },
      reserveTerminal: () { calls.add('reserve'); return true; },
      onLeaseRegisteredWithAdmission: (_, evidence) { calls.add('register'); received = evidence; },
      enterStoryControl: () {}, exitStoryControl: () {});
    final acquiring = coordinator.acquire(reuseExisting: false);
    expect(calls, ['query']);
    expect(coordinator.currentLease, isNull);
    const evidence = UnityHostAdmissionEvidence(nativeIncarnation: 'registry', admissionRevision: 9);
    query.complete(evidence);
    expect(await acquiring, isNotNull);
    expect(calls, ['query', 'reserve', 'register']);
    expect(received, same(evidence));
    await coordinator.dispose(); lifecycle.dispose();
  });

  test('story.control.entry.registration-slot-blocks-new-visit', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var busy = true;
    var reserved = 0;
    var entered = 0;
    final coordinator = StoryControlLeaseCoordinator(sessionLifecycle: lifecycle,
      sceneRegistrationBusy: () => busy,
      reserveTerminal: () { reserved++; return true; },
      enterStoryControl: () { entered++; }, exitStoryControl: () {});
    expect(await coordinator.acquire(reuseExisting: false), isNull);
    expect(reserved, 0);
    expect(entered, 0);
    expect(coordinator.exitChannelBusy, isTrue);
    busy = false;
    expect(await coordinator.acquire(reuseExisting: false), isNotNull);
    expect(reserved, 1);
    expect(entered, 1);
    await coordinator.dispose();
    lifecycle.dispose();
  });

  test('story.control.entry.registers-before-device-wait', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final ready = Completer<void>();
    final entered = Completer<void>();
    final clock = _Clock()..elapsedMilliseconds = 42;
    final bridge = UnityDeviceBridge(clock: clock);
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {
        entered.complete();
        return ready.future;
      },
      exitStoryControl: () {},
    );
    addTearDown(() async {
      if (!ready.isCompleted) ready.complete();
      await coordinator.dispose();
      lifecycle.dispose();
    });
    final acquiring = coordinator.acquire(
      onRegistered: (lease) {
        expect(bridge.beginVisit(UnityDeviceVisit(
          sessionGeneration: lease.sessionGeneration,
          token: lease.token,
        )), isTrue);
      },
    );
    await entered.future;
    expect(bridge.visit?.token, coordinator.currentLease?.token);
    expect(bridge.startupDeadlineMs, 30042);
    clock.elapsedMilliseconds = 5000;
    ready.complete();
    final lease = await acquiring;
    expect(lease?.token, bridge.visit?.token);
    expect(bridge.startupDeadlineMs, 30042);
  });

  test('story.control.entry.failure-rejects-before-device-work', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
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
    await expectLater(
      coordinator.acquire(onRegistered: (_) => throw StateError('stale')),
      throwsStateError,
    );
    expect(enterCalls, 0);
    expect(coordinator.currentLease, isNull);
  });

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
    expect(await exit, isTrue);
    expect(coordinator.currentLease, isNull);
    expect(exitCalls, 1);
    entered.complete();

    expect((await acquire)?.phase, StoryControlPhase.entering);
    expect(coordinator.currentLease, isNull);
    expect(exitCalls, 1);
  });

  test('story.control.release.pending-device-work-does-not-block-next-visit', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final entering = Completer<void>();
    final cleaning = Completer<void>();
    final registered = <int>[];
    final released = <int>[];
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () => entering.future,
      exitStoryControl: () => cleaning.future,
      onLeaseRegistered: (lease) => registered.add(lease.token),
      onLeaseReleased: (lease) => released.add(lease.token),
    );
    addTearDown(() async {
      if (!entering.isCompleted) entering.complete();
      if (!cleaning.isCompleted) cleaning.complete();
      await coordinator.dispose();
      lifecycle.dispose();
    });
    final first = await coordinator.acquire();
    expect(first, isNotNull);
    expect(await coordinator.release(first!.token, reason: 'exit'), isTrue);
    expect(released, [first.token]);
    final second = await coordinator.acquire();
    expect(second, isNotNull);
    expect(second!.token, isNot(first.token));
    expect(registered, [first.token, second.token]);
    expect(await coordinator.release(first.token, reason: 'late-exit'), isFalse);
    entering.complete();
    cleaning.complete();
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.currentLease?.token, second.token);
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

      expect(await acquire, isNotNull);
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

class _Clock implements UnityDeviceClock {
  @override
  int elapsedMilliseconds = 0;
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
