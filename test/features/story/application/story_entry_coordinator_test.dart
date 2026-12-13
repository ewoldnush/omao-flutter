import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_entry_coordinator.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

class _Repository implements StoryRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

StoryBridgeService _service() => StoryBridgeService(enableLegacyTestTransport: true, 
  unityMessages: const Stream.empty(),
  sendToUnity: (_) async {},
  showUnity: () async {},
  showFlutter: () async {},
  initUnityEngine: () async {},
  storyRepository: _Repository(),
  invalidateStoryProgress: (_, _) {},
  invalidateStoryCheckpoints: (_) {},
  listenToUnityMessages: false,
);

const target = StoryEntryTarget(characterId: 'a', sceneId: 'b', storyId: 'c');

void main() {
  test('story.entry.platform-failure.explicit-retry-uses-new-attempt', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(sessions: sessions, nowMs: () => time.elapsed.inMilliseconds);
      final original = coordinator.begin(target)!;
      coordinator.acceptGate(original);
      StoryEntryResult? failed;
      var shows = 0;
      coordinator.startHost(original, StoryStartupOperations(
        initialize: () async => throw PlatformException(code: 'unavailable'), pause: null,
        show: () async { shows++; })).then((result) => failed = result);
      time.flushMicrotasks();
      expect(failed?.status, StoryEntryStatus.failed);
      expect(shows, 0);
      final next = coordinator.begin(target)!;
      coordinator.acceptGate(next);
      StoryEntryResult? retried;
      coordinator.startHost(next, StoryStartupOperations(initialize: () async {}, pause: null,
        show: () async { shows++; })).then((result) => retried = result);
      time.flushMicrotasks();
      expect(retried?.status, StoryEntryStatus.launchAccepted);
      expect(coordinator.isCurrent(original), isFalse);
      expect(shows, 1);
      coordinator.dispose(); sessions.dispose();
    });
  });

  test('story.entry.failure.interrupts-binding-and-host-observation', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(sessions: sessions, nowMs: () => time.elapsed.inMilliseconds);
      final registry = StoryDataBindingRegistry();
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      final initialization = Completer<void>();
      StoryEntryResult? hostResult;
      var bindingFinished = false;
      coordinator.startHost(handle, StoryStartupOperations(initialize: () => initialization.future,
        pause: null, show: () async {})).then((value) => hostResult = value);
      coordinator.waitForBinding(handle, registry).then((_) => bindingFinished = true);
      coordinator.markFailed(handle);
      time.flushMicrotasks();
      expect(hostResult?.status, StoryEntryStatus.cancelled);
      expect(bindingFinished, isTrue);
      initialization.complete();
      time.flushMicrotasks();
      expect(hostResult?.status, StoryEntryStatus.cancelled);
      registry.dispose(); coordinator.dispose(); sessions.dispose();
    });
  });
  test('story.entry.direct-completion.requires-relay-and-retains-history', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(sessions: sessions, nowMs: () => time.elapsed.inMilliseconds);
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      coordinator.recordLaunchAccepted(handle);
      expect(coordinator.markCompleted(handle, requiresBootstrap: true), isFalse);
      coordinator.recordBootstrap(handle, attempted: true, relayed: true);
      expect(coordinator.markCompleted(handle, requiresBootstrap: true), isTrue);
      time.elapse(const Duration(seconds: 121));
      expect(coordinator.isCurrent(handle), isTrue);
      coordinator.cancel(handle);
      expect(handle.completion, StoryEntryCompletion.completed);
      expect(coordinator.isCurrent(handle), isFalse);
      coordinator.dispose();
      sessions.dispose();
    });
  });

  test('story.entry.admission.cancelled-query-cannot-complete-attempt', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(sessions: sessions, nowMs: () => time.elapsed.inMilliseconds);
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      final query = Completer<String>();
      String? result = 'waiting';
      coordinator.waitForAdmission(handle, () => query.future).then((value) => result = value);
      coordinator.cancel(handle);
      time.flushMicrotasks();
      expect(result, isNull);
      query.complete('late-evidence');
      time.flushMicrotasks();
      expect(result, isNull);
      coordinator.dispose(); sessions.dispose();
    });
  });

  test('story.entry.admission.original-deadline-rejects-late-evidence', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(sessions: sessions, nowMs: () => time.elapsed.inMilliseconds);
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      final query = Completer<String>();
      String? result = 'waiting';
      coordinator.waitForAdmission(handle, () => query.future).then((value) => result = value);
      time.elapse(const Duration(seconds: 120));
      time.flushMicrotasks();
      expect(result, isNull);
      query.complete('late-evidence');
      time.flushMicrotasks();
      expect(result, isNull);
      coordinator.dispose(); sessions.dispose();
    });
  });
  test('story.entry.binding-wait.is-bounded', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(
        sessions: sessions,
        nowMs: () => time.elapsed.inMilliseconds,
      );
      final registry = StoryDataBindingRegistry();
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      var completed = false;
      StoryDataBinding? result;
      coordinator.waitForBinding(handle, registry).then((value) {
        result = value;
        completed = true;
      });
      time.elapse(const Duration(seconds: 119));
      expect(completed, isFalse);
      time.elapse(const Duration(seconds: 1));
      time.flushMicrotasks();
      expect(completed, isTrue);
      expect(result, isNull);
      final service = _service();
      registry.register(
        session: sessions.activeLease!,
        storageEpoch: 1,
        service: service,
      );
      time.flushMicrotasks();
      expect(result, isNull);
      registry.dispose();
      service.dispose();
      coordinator.dispose();
      sessions.dispose();
    });
  });

  test('story.entry.concurrent-launch.shares-current-attempt', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(
        sessions: sessions,
        nowMs: () => time.elapsed.inMilliseconds,
      );
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      final pending = Completer<void>();
      var initializations = 0;
      var shows = 0;
      final operations = StoryStartupOperations(
        initialize: () {
          initializations++;
          return pending.future;
        },
        pause: null,
        show: () async {
          shows++;
        },
      );
      final first = coordinator.startHost(handle, operations);
      final second = coordinator.startHost(handle, operations);
      expect(identical(first, second), isTrue);
      pending.complete();
      time.flushMicrotasks();
      expect(initializations, 1);
      expect(shows, 1);
      coordinator.dispose();
      sessions.dispose();
    });
  });

  test('story.entry.startup-timeout.ignores-late-initialization', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(
        sessions: sessions,
        nowMs: () => time.elapsed.inMilliseconds,
      );
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      final pending = Completer<void>();
      var showCalls = 0;
      StoryEntryResult? result;
      coordinator
          .startHost(
            handle,
            StoryStartupOperations(
              initialize: () => pending.future,
              pause: null,
              show: () async {
                showCalls++;
              },
            ),
          )
          .then((value) => result = value);
      time.elapse(const Duration(seconds: 120));
      time.flushMicrotasks();
      expect(result?.status, StoryEntryStatus.failed);
      pending.complete();
      time.flushMicrotasks();
      expect(showCalls, 0);
      coordinator.dispose();
      sessions.dispose();
    });
  });

  test('story.entry.session-change.cancels-pending-startup', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(
        sessions: sessions,
        nowMs: () => time.elapsed.inMilliseconds,
      );
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      final pending = Completer<void>();
      var showCalls = 0;
      StoryEntryResult? result;
      coordinator
          .startHost(
            handle,
            StoryStartupOperations(
              initialize: () => pending.future,
              pause: null,
              show: () async {
                showCalls++;
              },
            ),
          )
          .then((value) => result = value);
      final termination = sessions.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      sessions.completeTermination(termination);
      sessions.beginSession('b');
      time.flushMicrotasks();
      expect(result?.status, StoryEntryStatus.cancelled);
      pending.complete();
      time.flushMicrotasks();
      expect(showCalls, 0);
      coordinator.dispose();
      sessions.dispose();
    });
  });

  test('story.entry.launch-accepted.deadline-remains-active', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(
        sessions: sessions,
        nowMs: () => time.elapsed.inMilliseconds,
      );
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      bool? expired;
      coordinator.waitForEntryDeadline(handle).then((value) => expired = value);
      time.elapse(const Duration(seconds: 119));
      expect(expired, isNull);
      time.elapse(const Duration(seconds: 1));
      time.flushMicrotasks();
      expect(expired, isTrue);
      coordinator.dispose();
      sessions.dispose();
    });
  });

  test('story.entry.visit-change.rejects-late-startup', () {
    fakeAsync((time) {
      final sessions = SessionLifecycle()..beginSession('a');
      final coordinator = StoryEntryCoordinator(
        sessions: sessions,
        nowMs: () => time.elapsed.inMilliseconds,
      );
      final handle = coordinator.begin(target)!;
      coordinator.acceptGate(handle);
      final pending = Completer<void>();
      var visitCurrent = true;
      var showCalls = 0;
      StoryEntryResult? result;
      coordinator
          .startHost(
            handle,
            StoryStartupOperations(
              initialize: () => pending.future,
              pause: null,
              show: () async {
                showCalls++;
              },
            ),
            isVisitCurrent: () => visitCurrent,
          )
          .then((value) => result = value);
      visitCurrent = false;
      pending.complete();
      time.flushMicrotasks();
      expect(result?.status, StoryEntryStatus.cancelled);
      expect(showCalls, 0);
      coordinator.dispose();
      sessions.dispose();
    });
  });

  test('story.entry.deadline.propagates-to-bridge', () {
    final bridge = UnityDeviceBridge(clock: StopwatchUnityDeviceClock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    final deadline = bridge.clock.elapsedMilliseconds + 110000;
    expect(bridge.beginVisit(visit, startupDeadlineMs: deadline), isTrue);
    expect(bridge.startupDeadlineMs, deadline);
    expect(bridge.beginVisit(visit), isTrue);
    expect(bridge.startupDeadlineMs, deadline);
    bridge.endVisit(visit);
    bridge.dispose();
  });

  test('story.entry.direct-scene.waits-for-host-evidence', () {
    final messages = <Object>[];
    final service = StoryBridgeService(enableLegacyTestTransport: true, 
      unityMessages: const Stream.empty(),
      sendToUnity: (message) async {
        messages.add(message);
      },
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _Repository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final result = service.acceptStartedScene(
      characterId: 'a',
      sceneId: 'b',
      storyId: 'c',
    );
    expect(result.status, StoryEntryStatus.launchAccepted);
    expect(messages, isEmpty);
    service.dispose();
  });

  test('story.entry.identity.account-reentry-revokes-old-attempt', () async {
    final sessions = SessionLifecycle()..beginSession('a');
    final coordinator = StoryEntryCoordinator(
      sessions: sessions,
      nowMs: () => 0,
    );
    final old = coordinator.begin(target)!;
    final termination = sessions.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    sessions.completeTermination(termination);
    sessions.beginSession('b');
    final second = sessions.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    sessions.completeTermination(second);
    sessions.beginSession('a');
    expect(old.isCancelled, isTrue);
    expect(coordinator.isCurrent(old), isFalse);
    expect(coordinator.isCurrent(coordinator.begin(target)!), isTrue);
    await coordinator.dispose();
    sessions.dispose();
  });

  test('story.entry.deadline.accepts-only-original-budget', () async {
    var now = 100;
    final sessions = SessionLifecycle()..beginSession('a');
    final coordinator = StoryEntryCoordinator(
      sessions: sessions,
      nowMs: () => now,
    );
    final entry = coordinator.begin(target)!;
    expect(entry.deadlineMs, isNull);
    expect(coordinator.acceptGate(entry), isTrue);
    expect(entry.deadlineMs, 120100);
    now = 90000;
    expect(coordinator.acceptGate(entry), isTrue);
    expect(entry.deadlineMs, 120100);
    now = 120100;
    expect(coordinator.isCurrent(entry), isFalse);
    expect(coordinator.acceptGate(entry), isFalse);
    await coordinator.dispose();
    sessions.dispose();
  });

  test('story.entry.binding.replacement-revokes-original-service', () {
    final sessions = SessionLifecycle()..beginSession('a');
    final registry = StoryDataBindingRegistry();
    final firstService = _service();
    final secondService = _service();
    final first = registry.register(
      session: sessions.activeLease!,
      storageEpoch: 1,
      service: firstService,
    );
    final second = registry.register(
      session: sessions.activeLease!,
      storageEpoch: 2,
      service: secondService,
    );
    expect(first.isCurrent, isFalse);
    expect(registry.current, same(second));
    expect(second.revision, greaterThan(first.revision));
    registry.revoke(first);
    expect(registry.current, same(second));
    registry.revoke(second);
    expect(registry.current, isNull);
    registry.dispose();
    firstService.dispose();
    secondService.dispose();
    sessions.dispose();
  });

  test('story.entry.identity.supersession-cancels-prior-attempt', () async {
    final sessions = SessionLifecycle()..beginSession('a');
    final coordinator = StoryEntryCoordinator(
      sessions: sessions,
      nowMs: () => 0,
    );
    final first = coordinator.begin(target)!;
    final second = coordinator.begin(target)!;
    expect(first.isCancelled, isTrue);
    coordinator.cancel(first);
    expect(coordinator.isCurrent(second), isTrue);
    await coordinator.dispose();
    sessions.dispose();
  });
}
