import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/device_grant_ledger.dart';
import 'package:omao_app/bridges/unity_device/story_unity_device_bridge.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';

const _target = DeviceSignalControlTarget(logicalDeviceId: 'device', connectionSessionId: 1);
const _visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);

final class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) => throw UnimplementedError();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() => throw UnimplementedError();
}

DeviceOutputGrant _grant([DeviceSignalControlTarget target = _target]) => DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
    target: target, owner: DeviceOutputOwner.story, output: _Output());

final class _Actions implements DeviceControlActions {
  final controllers = <StreamController<DeviceOutputControlState>>[];
  final releases = <DeviceOutputGrant>[];
  final release = Completer<void>();
  Completer<void>? cancelBarrier;
  Completer<void>? internalCancelTail;
  bool internalCancelStarted = false;
  final throwingWatches = <int>{};
  int watchCalls = 0;
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) {
    watchCalls++;
    if (throwingWatches.contains(watchCalls)) throw StateError('watch failed');
    final controller = StreamController<DeviceOutputControlState>(sync: true,
      onCancel: () {
        if (internalCancelTail != null) internalCancelStarted = true;
        return cancelBarrier?.future;
      });
    controllers.add(controller);
    return controller.stream;
  }
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) { releases.add(grant); return release.future; }
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId, required int connectionSessionId,
      required DeviceOutputOwner owner, required String requestId}) => throw UnimplementedError();
}

void main() {
  test('bridge.grant-ledger.reordered-grants.cleans-only-observed-original', () {
    fakeAsync((time) {
      final actions = _Actions();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final old = _grant();
      final oldRecord = ledger.register(_visit, old);
      final stream = actions.controllers.single;
      stream.add(DeviceOutputControlState.granted(old, revision: 1));
      stream.add(const DeviceOutputControlState.transitioning(_target, revision: 2));
      ledger.endRoute(old);
      final other = _grant();
      final otherRecord = ledger.register(const UnityDeviceVisit(sessionGeneration: 2, token: 2), other);
      stream.add(DeviceOutputControlState.granted(other, revision: 3));
      expect(oldRecord.bindingEnded, isTrue);
      expect(otherRecord.grantObservedRevision, 3);
      stream.add(DeviceOutputControlState.granted(old, revision: 2));
      expect(actions.releases, isEmpty);
      expect(oldRecord.bindingEnded, isTrue);
      stream.add(DeviceOutputControlState.granted(old, revision: 4));
      expect(oldRecord.bindingEnded, isFalse);
      expect(oldRecord.routeEnded, isTrue);
      expect(actions.releases, [same(old)]);
      stream.add(DeviceOutputControlState.granted(old, revision: 5));
      expect(actions.releases, hasLength(1));
      expect(otherRecord.routeEnded, isFalse);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.late-negative-needs-grant-evidence', () {
    fakeAsync((time) {
      final actions = _Actions();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final a = _grant();
      ledger.register(_visit, a);
      final stream = actions.controllers.single;
      stream.add(const DeviceOutputControlState.idle(_target, revision: 5));
      final b = _grant();
      final record = ledger.register(_visit, b);
      ledger.endRoute(b);
      stream.add(const DeviceOutputControlState.idle(_target, revision: 6));
      expect(record.bindingEnded, isFalse);
      expect(actions.releases, isEmpty);
      stream.add(DeviceOutputControlState.granted(b, revision: 7));
      expect(actions.releases, [same(b)]);
      ledger.endRoute(b);
      expect(actions.releases, hasLength(1));
      stream.add(const DeviceOutputControlState.idle(_target, revision: 8));
      expect(record.bindingEnded, isTrue);
      expect(ledger.isIsolated(_target), isTrue); // release remains in flight
      actions.release.complete();
      time.flushMicrotasks();
      expect(ledger.isIsolated(_target), isFalse);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.recovery-waits-for-cancel-and-processes-same-revision', () {
    fakeAsync((time) {
      final actions = _Actions()
        ..cancelBarrier = Completer<void>()
        ..internalCancelTail = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 3));
      actions.controllers.first.addError(StateError('observation failed'));
      expect(actions.controllers, hasLength(1));
      expect(actions.releases, isEmpty);
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      expect(actions.controllers, hasLength(2));
      expect(actions.internalCancelStarted, isTrue);
      expect(actions.internalCancelTail!.isCompleted, isFalse);
      actions.controllers.last.add(DeviceOutputControlState.granted(grant, revision: 3));
      expect(actions.releases, [same(grant)]);
      actions.controllers.last.add(DeviceOutputControlState.granted(grant, revision: 3));
      expect(actions.releases, hasLength(1));
      actions.controllers.last.addError(StateError('second failure'));
      time.flushMicrotasks();
      expect(actions.controllers, hasLength(2));
      expect(ledger.isIsolated(_target), isTrue);
      ledger.sessionEnded(_target);
      expect(ledger.isIsolated(_target), isFalse);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.recovery-deadline-never-reopens', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 1));
      actions.controllers.first.addError(StateError('observation failed'));
      time.elapse(const Duration(seconds: 2));
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      expect(actions.controllers, hasLength(1));
      expect(actions.releases, isEmpty);
      expect(ledger.isIsolated(_target), isTrue);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.original-call-deadline-survives-route-end', () {
    fakeAsync((time) {
      final actions = _Actions();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      final call = Completer<void>();
      final operation = ledger.trackOperation(grant, call.future, deadlineMs: 1000);
      expect(ledger.trackOperation(grant, call.future, deadlineMs: 2000), same(operation));
      ledger.endRoute(grant);
      time.elapse(const Duration(seconds: 1));
      expect(operation.expired, isTrue);
      expect(operation.pending, isTrue);
      expect(actions.releases, isEmpty);
      call.complete();
      time.flushMicrotasks();
      expect(operation.pending, isFalse);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.transitioning.defers-release', () {
    fakeAsync((time) {
      final actions = _Actions();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      final record = ledger.register(_visit, grant);
      final stream = actions.controllers.first;
      stream.add(DeviceOutputControlState.granted(grant, revision: 1));
      stream.add(const DeviceOutputControlState.transitioning(_target, revision: 2));
      ledger.endRoute(grant);
      expect(record.bindingEnded, isFalse);
      expect(actions.releases, isEmpty);
      stream.add(DeviceOutputControlState.granted(grant, revision: 3));
      expect(actions.releases, [same(grant)]);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.recovery-first-snapshot.covers-registered-grants', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final a = _grant();
      ledger.register(_visit, a);
      actions.controllers.first.add(const DeviceOutputControlState.idle(_target, revision: 1));
      actions.controllers.first.addError(StateError('observation failed'));
      final b = _grant();
      final record = ledger.register(_visit, b);
      ledger.endRoute(b);
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      actions.controllers.last.add(const DeviceOutputControlState.idle(_target, revision: 1));
      expect(record.bindingEnded, isTrue);
      expect(actions.releases, isEmpty);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.old-generation.ignores-queued-state', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final queued = <void Function()>[];
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds,
          onChanged: () {}, dispatch: queued.add);
      final grant = _grant();
      final record = ledger.register(_visit, grant);
      final old = actions.controllers.first;
      old.add(DeviceOutputControlState.granted(grant, revision: 1));
      queued.removeAt(0)();
      old.addError(StateError('lost'));
      old.add(const DeviceOutputControlState.idle(_target, revision: 2));
      queued.removeAt(0)();
      queued.removeAt(0)();
      expect(record.bindingEnded, isFalse);
      expect(actions.releases, isEmpty);
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      queued.removeAt(0)();
      actions.controllers.last.add(DeviceOutputControlState.granted(grant, revision: 1));
      queued.removeAt(0)();
      expect(actions.releases, [same(grant)]);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.watch-throws.limits-recovery', () {
    fakeAsync((time) {
      final actions = _Actions()..throwingWatches.addAll({1, 2});
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      expect(actions.watchCalls, 2);
      expect(ledger.isIsolated(_target), isTrue);
      expect(actions.releases, isEmpty);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.invalid-recovery-snapshot.remains-isolated', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 3));
      actions.controllers.first.addError(StateError('lost'));
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      actions.controllers.last.add(const DeviceOutputControlState.idle(_target, revision: 2));
      expect(ledger.isIsolated(_target), isTrue);
      expect(actions.releases, isEmpty);
      expect(actions.watchCalls, 2);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.recovery-snapshot.excludes-later-grant', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      ledger.register(_visit, _grant());
      actions.controllers.first.add(const DeviceOutputControlState.idle(_target, revision: 1));
      actions.controllers.first.addError(StateError('lost'));
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      final later = _grant();
      final record = ledger.register(_visit, later);
      ledger.endRoute(later);
      actions.controllers.last.add(const DeviceOutputControlState.idle(_target, revision: 1));
      expect(record.bindingEnded, isFalse);
      expect(ledger.isIsolated(_target), isTrue);
      expect(actions.releases, isEmpty);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.release-timeout.retains-original-call', () {
    fakeAsync((time) {
      final actions = _Actions();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      final record = ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 1));
      ledger.endRoute(grant);
      actions.controllers.first.add(const DeviceOutputControlState.idle(_target, revision: 2));
      time.elapse(const Duration(seconds: 2));
      expect(record.cleanupUnknown, isTrue);
      expect(record.releaseCall, GrantReleaseCall.pending);
      expect(ledger.isIsolated(_target), isTrue);
      ledger.endRoute(grant);
      expect(actions.releases, hasLength(1));
      actions.release.complete();
      time.flushMicrotasks();
      expect(record.releaseCall, GrantReleaseCall.completed);
      expect(ledger.isIsolated(_target), isFalse);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.session-end.preserves-late-grant-identity', () {
    fakeAsync((time) {
      final actions = _Actions();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      ledger.sessionEnded(_target);
      final grant = _grant();
      final record = ledger.register(_visit, grant);
      ledger.endRoute(grant);
      expect(record.bindingEnded, isTrue);
      expect(record.grant, same(grant));
      expect(actions.watchCalls, 0);
      expect(actions.releases, isEmpty);
      expect(ledger.isIsolated(_target), isFalse);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.recovery-first-missing.expires-original-budget', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 1));
      actions.controllers.first.addError(StateError('lost'));
      time.elapse(const Duration(milliseconds: 1500));
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      expect(actions.watchCalls, 2);
      time.elapse(const Duration(milliseconds: 500));
      expect(ledger.isIsolated(_target), isTrue);
      expect(actions.releases, isEmpty);
      expect(actions.watchCalls, 2);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.recovery-conflicting-revision.rejects-snapshot', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 3));
      actions.controllers.first.addError(StateError('lost'));
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      actions.controllers.last.add(const DeviceOutputControlState.idle(_target, revision: 3));
      expect(ledger.isIsolated(_target), isTrue);
      expect(actions.releases, isEmpty);
      expect(actions.watchCalls, 2);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.recovery-after-release.does-not-repeat-call', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 1));
      ledger.endRoute(grant);
      actions.controllers.first.addError(StateError('lost'));
      actions.cancelBarrier!.complete();
      time.flushMicrotasks();
      actions.controllers.last.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(actions.releases, hasLength(1));
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.cancel-failure.prevents-resubscription', () {
    fakeAsync((time) {
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 1));
      actions.controllers.first.addError(StateError('lost'));
      actions.cancelBarrier!.completeError(StateError('cancel failed'));
      time.flushMicrotasks();
      expect(actions.watchCalls, 1);
      expect(actions.releases, isEmpty);
      expect(ledger.isIsolated(_target), isTrue);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.stream-done.starts-single-recovery', () {
    fakeAsync((time) {
      final actions = _Actions();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final grant = _grant();
      ledger.register(_visit, grant);
      actions.controllers.first.add(DeviceOutputControlState.granted(grant, revision: 1));
      unawaited(actions.controllers.first.close());
      time.flushMicrotasks();
      expect(actions.watchCalls, 2);
      actions.controllers.last.add(const DeviceOutputControlState.transitioning(_target, revision: 2));
      expect(actions.releases, isEmpty);
      expect(ledger.isIsolated(_target), isTrue);
      ledger.dispose();
    });
  });

  test('bridge.grant-ledger.session-isolation.does-not-block-other-session', () {
    fakeAsync((time) {
      const other = DeviceSignalControlTarget(logicalDeviceId: 'device', connectionSessionId: 2);
      final actions = _Actions()..cancelBarrier = Completer<void>();
      final ledger = DeviceGrantLedger(actions: actions, nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final old = _grant();
      final current = _grant(other);
      ledger.register(_visit, old);
      ledger.register(_visit, current);
      actions.controllers[0].add(DeviceOutputControlState.granted(old, revision: 1));
      actions.controllers[1].add(DeviceOutputControlState.granted(current, revision: 1));
      actions.controllers[0].addError(StateError('lost'));
      expect(ledger.isIsolated(_target), isTrue);
      expect(ledger.isIsolated(other), isFalse);
      ledger.endRoute(current);
      expect(actions.releases, [same(current)]);
      ledger.sessionEnded(_target);
      expect(ledger.isIsolated(_target), isFalse);
      expect(ledger.isIsolated(other), isTrue);
      ledger.dispose();
    });
  });
}
