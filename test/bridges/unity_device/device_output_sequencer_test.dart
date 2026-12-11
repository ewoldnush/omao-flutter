import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/device_output_dispatch.dart';
import 'package:omao_app/bridges/unity_device/device_cleanup_tracker.dart';
import 'package:omao_app/bridges/unity_device/device_output_executor.dart';
import 'package:omao_app/bridges/unity_device/device_output_sequencer.dart';
import 'package:omao_app/bridges/unity_device/story_unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_output_binding.dart';
import 'package:omao_app/bridges/unity_device/unity_signal.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';

final class _Output implements DeviceSignalOutput {
  final frames = <DeviceSignalFrame>[];
  final completions = <Completer<DeviceOutputSubmissionResult>>[];
  final idleCompletions = <Completer<DeviceOutputSubmissionResult>>[];
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) {
    frames.add(frame);
    final completer = Completer<DeviceOutputSubmissionResult>();
    completions.add(completer);
    return completer.future;
  }
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() {
    final completer = Completer<DeviceOutputSubmissionResult>();
    idleCompletions.add(completer);
    return completer.future;
  }
}

final class _ManualTimer implements Timer {
  _ManualTimer(this.callback);
  final void Function() callback;
  bool active = true;
  @override
  bool get isActive => active;
  @override
  int get tick => 0;
  @override
  void cancel() { active = false; }
  void fire() { if (active) { active = false; callback(); } }
}

final class _CleanupActions implements DeviceControlActions {
  final released = <DeviceOutputGrant>[];
  final states = StreamController<DeviceOutputControlState>.broadcast(sync: true);
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async { released.add(grant); }
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) => states.stream;
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId, required int connectionSessionId,
      required DeviceOutputOwner owner, required String requestId}) => throw UnimplementedError();
}

final class _Fixture {
  _Fixture(String id) {
    addTearDown(() {
      _cleanup?.dispose();
      return cleanupActions.states.close();
    });
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: DeviceSignalControlTarget(logicalDeviceId: id, connectionSessionId: 1),
      owner: DeviceOutputOwner.story,
      output: output,
    );
    binding = UnityOutputBinding(playbackGeneration: 1, grant: grant);
    executor = DeviceOutputExecutor(grant: grant, capability: UnityDeviceCapabilitySnapshot(
      logicalDeviceId: id, connectionSessionId: 1, capabilityVersion: 1,
      supportedChannels: const {WaveformChannel.swing},
    ));
  }
  final output = _Output();
  final cleanupActions = _CleanupActions();
  DeviceCleanupTracker? _cleanup;
  DeviceCleanupTracker cleanup(FakeAsync async) => attach(_cleanup ??= DeviceCleanupTracker(
    actions: cleanupActions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {},
  ));
  DeviceCleanupTracker attach(DeviceCleanupTracker tracker) {
    if (!tracker.grantLedger.contains(executor.grant)) {
      tracker.grantLedger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), executor.grant);
      cleanupActions.states.add(DeviceOutputControlState.granted(executor.grant, revision: 1));
    }
    return tracker;
  }
  late final UnityOutputBinding binding;
  late final DeviceOutputExecutor executor;

  DeviceOutputBranch branch(Map<String, dynamic> values, int at) => DeviceOutputDispatch.capture(
    signal: UnitySignal.parse(values, at)!,
    snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: at, bindings: [binding]),
    executors: {binding.grant.id: executor}, isCurrent: (_) => true,
  ).branches.single;
}

void main() {
  test('bridge.output.frame-timer.stale-callback-cannot-reschedule-replacement', () {
    fakeAsync((time) {
      var now = 0;
      final fixture = _Fixture('a');
      final tracker = fixture.attach(DeviceCleanupTracker(actions: fixture.cleanupActions,
        nowMs: () => now, onChanged: () {}));
      final timers = <_ManualTimer>[];
      final events = <void Function()>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => now, isCurrent: (_) => true, dispatch: events.add,
        scheduleTimer: (_, callback) { final timer = _ManualTimer(callback); timers.add(timer); return timer; },
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10, 'delayMs': 10}, 0));
      timers.first.fire();
      sequencer.enqueue(fixture.branch({'swing': 20, 'delayMs': 20}, 0));
      final count = timers.length;
      events.removeAt(0)();
      expect(timers, hasLength(count));
      expect(fixture.output.frames, isEmpty);
      now = 20;
      timers.last.fire();
      events.removeAt(0)();
      expect(fixture.output.frames.single.levelOf(WaveformChannel.swing), 20);
      sequencer.dispose();
      tracker.dispose();
    });
  });

  test('bridge.output.submit-rechecks-frame-deadline-before-device-call', () {
    fakeAsync((time) {
      var now = 0;
      final fixture = _Fixture('a');
      final tracker = fixture.attach(DeviceCleanupTracker(actions: fixture.cleanupActions,
        nowMs: () => now, onChanged: () {}));
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => now, isCurrent: (_) => true,
        scheduleTimer: (_, callback) { now = 10; return _ManualTimer(callback); },
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 20, 'durationMs': 10}, 0));
      expect(fixture.output.frames, isEmpty);
      sequencer.dispose();
      tracker.dispose();
    });
  });

  test('bridge.idle.rechecks-stop-deadline-before-device-call', () {
    fakeAsync((time) {
      var now = 0;
      final fixture = _Fixture('a');
      final tracker = fixture.attach(DeviceCleanupTracker(actions: fixture.cleanupActions,
        nowMs: () => now, onChanged: () {}));
      final failures = <Object>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => now, isCurrent: (_) => true, onResult: (_, __) {},
        onIdleRequired: (_) { now = 2000; }, onFailure: (error, _) => failures.add(error));
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      expect(fixture.output.idleCompletions, isEmpty);
      expect(failures.single, isA<TimeoutException>());
      sequencer.dispose();
      tracker.dispose();
    });
  });

  test('bridge.idle.old-timer.cannot-reschedule-new-stop', () {
    fakeAsync((time) {
      final fixture = _Fixture('a');
      final tracker = fixture.cleanup(time);
      var now = 0;
      final timers = <_ManualTimer>[];
      final queue = <void Function()>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => now, isCurrent: (_) => true, dispatch: queue.add,
        scheduleTimer: (_, callback) { final timer = _ManualTimer(callback); timers.add(timer); return timer; },
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      timers.first.fire(); // Queued before completion, reduced afterwards.
      fixture.output.idleCompletions.first.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(queue, hasLength(2));
      queue.removeLast()();
      now = 2000;
      sequencer.enqueue(fixture.branch({'swing': 0}, 2000));
      expect(fixture.output.idleCompletions, hasLength(2));
      final count = timers.length;
      queue.removeAt(0)();
      expect(timers, hasLength(count));
      expect(fixture.executor.isUsable, isTrue);
      sequencer.dispose();
      tracker.dispose();
    });
  });

  test('bridge.idle.new-playback.waits-for-original-stop', () {
    fakeAsync((time) {
      final fixture = _Fixture('a');
      final tracker = fixture.cleanup(time);
      final current = <UnityOutputBinding>{fixture.binding};
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, isCurrent: current.contains,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      final replacement = UnityOutputBinding(playbackGeneration: 2, grant: fixture.executor.grant);
      current..clear()..add(replacement);
      final next = DeviceOutputDispatch.capture(signal: UnitySignal.parse({'swing': 20}, 0)!,
        snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: 0, bindings: [replacement]),
        executors: {replacement.grant.id: fixture.executor}, isCurrent: current.contains).branches.single;
      sequencer.enqueue(next);
      expect(fixture.output.frames, isEmpty);
      fixture.output.idleCompletions.single.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(fixture.output.frames.single.levelOf(WaveformChannel.swing), 20);
      sequencer.dispose();
      tracker.dispose();
    });
  });

  test('bridge.idle.earlier-stop.shortens-inflight-observation', () {
    fakeAsync((time) {
      final fixture = _Fixture('a');
      final tracker = fixture.cleanup(time);
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      time.elapse(const Duration(milliseconds: 500));
      sequencer.enqueue(fixture.branch({'swing': 0}, 500));
      expect(fixture.output.idleCompletions, hasLength(1));
      time.elapse(const Duration(milliseconds: 100));
      fixture.executor.requestStop(0);
      final operations = tracker.grantLedger.grants.single.operations;
      expect(operations, hasLength(2));
      expect(operations.every((operation) => operation.deadlineMs == 2000), isTrue);
      fixture.cleanupActions.states.add(DeviceOutputControlState.transitioning(fixture.executor.grant.target, revision: 2));
      tracker.grantLedger.endRoute(fixture.executor.grant);
      sequencer.dispose();
      time.elapse(const Duration(milliseconds: 1400));
      expect(operations.every((operation) => operation.expired), isTrue);
      expect(fixture.cleanupActions.released, isEmpty);
      tracker.dispose();
    });
  });

  test('bridge.output.unregistered-grant.rejects-executor', () {
    fakeAsync((time) {
      final fixture = _Fixture('a');
      final tracker = DeviceCleanupTracker(actions: fixture.cleanupActions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      expect(() => DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {}), throwsStateError);
      expect(fixture.cleanupActions.released, isEmpty);
      tracker.dispose();
    });
  });

  test('bridge.output.transitioning-idle.retains-deadline-and-cleans-once', () {
    fakeAsync((time) {
      final first = _Fixture('a');
      final second = _Fixture('b');
      final tracker = first.cleanup(time);
      DeviceOutputSequencer create(_Fixture fixture) => DeviceOutputSequencer(
        executor: fixture.executor, cleanupTracker: fixture.cleanup(time),
        nowMs: () => time.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      final a = create(first);
      final b = create(second);
      a.enqueue(first.branch({'swing': 0}, 0));
      final record = tracker.grantLedger.grants.single;
      expect(first.output.idleCompletions, hasLength(1));
      time.elapse(const Duration(milliseconds: 500));
      first.cleanupActions.states.add(DeviceOutputControlState.transitioning(first.executor.grant.target, revision: 2));
      tracker.grantLedger.endRoute(first.executor.grant);
      first.executor.invalidate();
      a.dispose();
      b.enqueue(second.branch({'swing': 40}, 500));
      expect(second.output.frames, hasLength(1));
      time.elapse(const Duration(milliseconds: 1500));
      expect(record.operations.every((operation) => operation.deadlineMs == 2000), isTrue);
      expect(record.cleanupUnknown, isTrue);
      expect(record.operations.any((operation) => operation.pending), isTrue);
      expect(first.cleanupActions.released, isEmpty);
      first.cleanupActions.states.add(DeviceOutputControlState.granted(first.executor.grant, revision: 3));
      expect(first.cleanupActions.released, [same(first.executor.grant)]);
      first.output.idleCompletions.single.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(first.output.frames, isEmpty);
      expect(first.cleanupActions.released, hasLength(1));
      expect(second.executor.isUsable, isTrue);
      b.dispose();
      tracker.dispose();
      second.cleanup(time).dispose();
    });
  });

  test('bridge.output.pending-stop.preserves-budget-after-route-loss', () {
    fakeAsync((time) {
      final fixture = _Fixture('a');
      final tracker = fixture.cleanup(time);
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      time.elapse(const Duration(milliseconds: 500));
      sequencer.enqueue(fixture.branch({'swing': 0}, 500));
      final record = tracker.grantLedger.grants.single;
      final stop = record.operations.singleWhere((operation) => operation.deadlineMs == 2500);
      fixture.cleanupActions.states.add(DeviceOutputControlState.transitioning(fixture.executor.grant.target, revision: 2));
      tracker.grantLedger.endRoute(fixture.executor.grant);
      fixture.executor.invalidate();
      sequencer.dispose();
      time.elapse(const Duration(milliseconds: 1999));
      expect(stop.expired, isFalse);
      expect(fixture.cleanupActions.released, isEmpty);
      time.elapse(const Duration(milliseconds: 1));
      expect(stop.expired, isTrue);
      expect(stop.pending, isFalse);
      expect(fixture.output.idleCompletions, isEmpty);
      expect(fixture.cleanupActions.released, isEmpty);
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(fixture.output.idleCompletions, isEmpty);
      tracker.dispose();
    });
  });

  test('bridge.output.late-safety-failure.retains-original-session-lock', () {
    fakeAsync((time) {
      final fixture = _Fixture('a');
      final tracker = fixture.cleanup(time);
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      fixture.cleanupActions.states.add(DeviceOutputControlState.transitioning(fixture.executor.grant.target, revision: 2));
      tracker.grantLedger.endRoute(fixture.executor.grant);
      fixture.executor.invalidate();
      sequencer.dispose();
      fixture.output.idleCompletions.single.complete(DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.safetyStopFailed));
      time.flushMicrotasks();
      fixture.cleanupActions.states.add(DeviceOutputControlState.idle(fixture.executor.grant.target, revision: 3));
      expect(tracker.isIsolated(fixture.executor.grant.target), isTrue);
      expect(fixture.cleanupActions.released, isEmpty);
      expect(tracker.isIsolated(const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2)), isFalse);
      tracker.dispose();
    });
  });

  test('bridge.sequencer.submit-result.enters-shared-reducer', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      var reducing = false;
      var results = 0;
      final tracker = DeviceCleanupTracker(actions: fixture.cleanupActions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {},
        dispatch: (callback) {
          expect(reducing, isFalse);
          reducing = true;
          try { callback(); } finally { reducing = false; }
        });
      fixture.attach(tracker);
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) { expect(reducing, isTrue); results++; },
        onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(results, 1);
      sequencer.dispose();
      tracker.dispose();
    });
  });

  test('bridge.sequencer.pending.retains-only-latest-frame', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      sequencer.enqueue(fixture.branch({'swing': 20}, 0));
      sequencer.enqueue(fixture.branch({'swing': 30}, 0));
      expect(fixture.output.frames.map((frame) => frame.levelOf(WaveformChannel.swing)), [10]);
      fixture.output.completions.first.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.output.frames.map((frame) => frame.levelOf(WaveformChannel.swing)), [10, 30]);
      expect(fixture.output.frames.last.durationMs, isNull);
      expect(fixture.output.frames.last.delayMs, 0);
      sequencer.dispose();
    });
  });

  test('bridge.sequencer.expired-window.never-submits', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      var now = 0;
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => now, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 30, 'delayMs': 20, 'durationMs': 10}, 0));
      now = 30;
      async.elapse(const Duration(milliseconds: 20));
      expect(fixture.output.frames, isEmpty);
      sequencer.dispose();
    });
  });

  test('bridge.sequencer.expiry.registers-stop-before-next-frame', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final stops = <DeviceExecutorIdle>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: stops.add, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 30, 'durationMs': 10}, 0));
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 10));
      expect(stops.single.receivedAtMs, 10);
      sequencer.enqueue(fixture.branch({'swing': 50}, 10));
      expect(fixture.output.frames, hasLength(1));
      sequencer.dispose();
    });
  });

  test('bridge.sequencer.devices.progress-independently', () {
    fakeAsync((async) {
      final first = _Fixture('a');
      final second = _Fixture('b');
      DeviceOutputSequencer create(_Fixture fixture) => DeviceOutputSequencer(
        executor: fixture.executor, cleanupTracker: fixture.cleanup(async), nowMs: () => async.elapsed.inMilliseconds,
        isCurrent: (_) => true, onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {},
      );
      final a = create(first);
      final b = create(second);
      a.enqueue(first.branch({'swing': 10}, 0));
      b.enqueue(second.branch({'swing': 20}, 0));
      expect(first.output.frames, hasLength(1));
      expect(second.output.frames, hasLength(1));
      second.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(first.output.completions.single.isCompleted, isFalse);
      a.dispose();
      b.dispose();
    });
  });

  test('bridge.sequencer.executor.rejects-duplicate-owner', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      DeviceOutputSequencer create() => DeviceOutputSequencer(
        executor: fixture.executor, cleanupTracker: fixture.cleanup(async), nowMs: () => async.elapsed.inMilliseconds,
        isCurrent: (_) => true, onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {},
      );
      final sequencer = create();
      expect(create, throwsStateError);
      sequencer.dispose();
      expect(create, throwsStateError);
    });
  });

  test('bridge.sequencer.stale-result.does-not-submit-pending', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      var current = true;
      var results = 0;
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => current,
        onResult: (_, __) => results++, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      sequencer.enqueue(fixture.branch({'swing': 20}, 0));
      current = false;
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.output.frames, hasLength(1));
      expect(results, 0);
      expect(fixture.executor.isUsable, isFalse);
      sequencer.dispose();
    });
  });

  test('bridge.idle.barrier.waits-before-next-submit', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      sequencer.enqueue(fixture.branch({'swing': 20}, 0));
      expect(fixture.output.frames, hasLength(1));
      expect(fixture.output.idleCompletions, isEmpty);
      fixture.output.completions.first.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.output.idleCompletions, hasLength(1));
      expect(fixture.output.frames, hasLength(1));
      fixture.output.idleCompletions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.output.frames.map((frame) => frame.levelOf(WaveformChannel.swing)), [10, 20]);
      sequencer.dispose();
    });
  });

  test('bridge.idle.repeated-stop.keeps-earliest-deadline', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final failures = <Object>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (error, _) => failures.add(error));
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      expect(fixture.output.idleCompletions, hasLength(1));
      async.elapse(const Duration(milliseconds: 1500));
      sequencer.enqueue(fixture.branch({'swing': 0}, 1500));
      expect(fixture.output.idleCompletions, hasLength(1));
      async.elapse(const Duration(milliseconds: 500));
      expect(failures.single, isA<TimeoutException>());
      expect(fixture.executor.isUsable, isFalse);
      expect(fixture.cleanupActions.released, [fixture.executor.grant]);
      fixture.output.idleCompletions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(failures, hasLength(1));
      sequencer.dispose();
    });
  });

  test('bridge.idle.timeout.includes-prior-submit-wait', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final failures = <Object>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (error, _) => failures.add(error));
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      async.elapse(const Duration(seconds: 2));
      expect(failures.single, isA<TimeoutException>());
      expect(fixture.output.idleCompletions, isEmpty);
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.output.idleCompletions, isEmpty);
      sequencer.dispose();
    });
  });

  test('bridge.idle.delay.pre-stops-active-frame', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      sequencer.enqueue(fixture.branch({'swing': 20, 'delayMs': 100}, 0));
      expect(fixture.output.idleCompletions, hasLength(1));
      expect(fixture.output.frames, hasLength(1));
      fixture.output.idleCompletions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 100));
      expect(fixture.output.frames, hasLength(2));
      sequencer.dispose();
    });
  });

  test('bridge.idle.old-generation.still-stops-original-grant', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      var current = true;
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => current,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      current = false;
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.output.idleCompletions, hasLength(1));
      fixture.output.idleCompletions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.executor.pendingIdle, isNull);
      sequencer.dispose();
    });
  });

  test('bridge.idle.rejected.never-releases-pending-frame', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final failures = <Object>[];
      final idleResults = <DeviceOutputSubmissionResult>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (error, _) => failures.add(error),
        onIdleResult: (_, result) => idleResults.add(result));
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      sequencer.enqueue(fixture.branch({'swing': 20}, 0));
      fixture.output.idleCompletions.single.complete(DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.safetyStopFailed,
      ));
      async.flushMicrotasks();
      expect(fixture.output.frames, isEmpty);
      expect(fixture.executor.isUsable, isFalse);
      expect(failures, hasLength(1));
      expect(idleResults.single.status, DeviceOutputSubmissionStatus.safetyStopFailed);
      sequencer.dispose();
    });
  });

  test('bridge.sequencer.rejection.closes-before-callback', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final next = fixture.branch({'swing': 20}, 0);
      late DeviceOutputSequencer sequencer;
      sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) => sequencer.enqueue(next), onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      fixture.output.completions.single.complete(DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.grantRevoked,
      ));
      async.flushMicrotasks();
      expect(fixture.output.frames, hasLength(1));
      expect(fixture.executor.isUsable, isFalse);
      sequencer.dispose();
    });
  });

  test('bridge.idle.wait-expiry.drops-stale-frame', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      sequencer.enqueue(fixture.branch({'swing': 20, 'delayMs': 10, 'durationMs': 10}, 0));
      async.elapse(const Duration(milliseconds: 20));
      fixture.output.idleCompletions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.output.frames, isEmpty);
      sequencer.dispose();
    });
  });

  test('bridge.idle.late-timer.uses-original-frame-end', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      var now = 0;
      final failures = <Object>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => now, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (error, _) => failures.add(error));
      sequencer.enqueue(fixture.branch({'swing': 10, 'durationMs': 10}, 0));
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      now = 2500;
      sequencer.enqueue(fixture.branch({'swing': 20, 'delayMs': 100}, 2500));
      expect(failures.single, isA<TimeoutException>());
      expect(fixture.output.idleCompletions, isEmpty);
      sequencer.dispose();
    });
  });

  test('bridge.output.submit-timeout.releases-only-hung-grant', () {
    fakeAsync((async) {
      final first = _Fixture('a');
      final second = _Fixture('b');
      final failures = <Object>[];
      DeviceOutputSequencer create(_Fixture fixture) => DeviceOutputSequencer(
        executor: fixture.executor, cleanupTracker: fixture.cleanup(async),
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (error, _) => failures.add(error),
      );
      final a = create(first);
      final b = create(second);
      a.enqueue(first.branch({'swing': 10}, 0));
      a.enqueue(first.branch({'swing': 20}, 0));
      b.enqueue(second.branch({'swing': 30}, 0));
      second.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 2));
      expect(failures.single, isA<TimeoutException>());
      expect(first.cleanupActions.released, [first.executor.grant]);
      expect(second.cleanupActions.released, isEmpty);
      expect(second.executor.isUsable, isTrue);
      first.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(first.output.frames, hasLength(1));
      expect(first.cleanupActions.released, hasLength(1));
      a.dispose();
      b.dispose();
    });
  });

  test('bridge.output.submit-result.checks-absolute-deadline', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      var now = 0;
      final failures = <Object>[];
      var results = 0;
      final sequencer = DeviceOutputSequencer(executor: fixture.executor,
        cleanupTracker: fixture.cleanup(async), nowMs: () => now, isCurrent: (_) => true,
        onResult: (_, __) => results++, onIdleRequired: (_) {}, onFailure: (error, _) => failures.add(error));
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      now = 2000;
      fixture.output.completions.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(results, 0);
      expect(failures.single, isA<TimeoutException>());
      expect(fixture.cleanupActions.released, [fixture.executor.grant]);
      sequencer.dispose();
    });
  });

  test('bridge.output.safety-failure.retains-exact-session-lock', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final tracker = fixture.cleanup(async);
      final sequencer = DeviceOutputSequencer(executor: fixture.executor,
        cleanupTracker: tracker, nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      fixture.output.idleCompletions.single.complete(DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.safetyStopFailed,
      ));
      async.flushMicrotasks();
      expect(fixture.cleanupActions.released, [fixture.executor.grant]);
      tracker.sessionEnded(fixture.executor.grant.target);
      expect(tracker.isIsolated(fixture.executor.grant.target), isTrue);
      expect(tracker.isIsolated(const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2)), isFalse);
      sequencer.dispose();
    });
  });

  test('bridge.output.submit-rejection.retains-safety-failure', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final tracker = fixture.cleanup(async);
      final results = <DeviceOutputSubmissionResult>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor,
        cleanupTracker: tracker, nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, result) => results.add(result), onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10}, 0));
      fixture.output.completions.single.complete(DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.safetyStopFailed,
      ));
      async.flushMicrotasks();
      expect(results.single.status, DeviceOutputSubmissionStatus.safetyStopFailed);
      expect(fixture.cleanupActions.released, [fixture.executor.grant]);
      expect(tracker.isIsolated(fixture.executor.grant.target), isTrue);
      sequencer.dispose();
    });
  });

  test('bridge.output.idle-error.releases-original-grant', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final failures = <Object>[];
      final sequencer = DeviceOutputSequencer(executor: fixture.executor,
        cleanupTracker: fixture.cleanup(async), nowMs: () => async.elapsed.inMilliseconds,
        isCurrent: (_) => true, onResult: (_, __) {}, onIdleRequired: (_) {},
        onFailure: (error, _) => failures.add(error));
      sequencer.enqueue(fixture.branch({'swing': 0}, 0));
      sequencer.enqueue(fixture.branch({'swing': 20}, 0));
      fixture.output.idleCompletions.single.completeError(StateError('idle failed'));
      async.flushMicrotasks();
      expect(failures, hasLength(1));
      expect(fixture.cleanupActions.released, [fixture.executor.grant]);
      expect(fixture.output.frames, isEmpty);
      expect(fixture.executor.isUsable, isFalse);
      sequencer.dispose();
    });
  });

  test('bridge.sequencer.replacement.accepted-supersedes-old-expiry', () {
    fakeAsync((async) {
      final fixture = _Fixture('a');
      final sequencer = DeviceOutputSequencer(executor: fixture.executor,
        cleanupTracker: fixture.cleanup(async), nowMs: () => async.elapsed.inMilliseconds,
        isCurrent: (_) => true, onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      sequencer.enqueue(fixture.branch({'swing': 10, 'durationMs': 10}, 0));
      fixture.output.completions.first.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      sequencer.enqueue(fixture.branch({'swing': 20}, 0));
      expect(fixture.output.frames, hasLength(2));
      async.elapse(const Duration(milliseconds: 10));
      expect(fixture.output.idleCompletions, isEmpty);
      fixture.output.completions.last.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(fixture.output.idleCompletions, isEmpty);
      expect(fixture.executor.isUsable, isTrue);
      sequencer.dispose();
    });
  });
}
