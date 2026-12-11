import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/device_preparation_coordinator.dart';
import 'package:omao_app/bridges/unity_device/device_cleanup_tracker.dart';
import 'package:omao_app/bridges/unity_device/device_grant_ledger.dart';
import 'package:omao_app/bridges/unity_device/story_unity_device_bridge.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';

final class _Request implements DeviceOutputRequest {
  _Request({this.cancelResult, this.onCancel});
  final completer = Completer<DeviceOutputGrantResult>();
  final Completer<DeviceOutputCancelResult>? cancelResult;
  final void Function()? onCancel;
  int cancellations = 0;
  @override
  Future<DeviceOutputGrantResult> get result => completer.future;
  @override
  Future<DeviceOutputCancelResult> cancel() async {
    cancellations++;
    onCancel?.call();
    return cancelResult == null ? DeviceOutputCancelResult.cancelled : await cancelResult!.future;
  }
}

final class _Actions implements DeviceControlActions {
  _Actions({this.independentObservations = false}) {
    states = independentObservations
        ? StreamController<DeviceOutputControlState>(
            sync: true, onCancel: () => recoveryCancel.future)
        : StreamController<DeviceOutputControlState>.broadcast(sync: true);
  }
  final bool independentObservations;
  final recoveryCancel = Completer<void>();
  StreamController<DeviceOutputControlState>? recoveryStates;
  final requests = <_Request>[];
  final releases = <DeviceOutputGrant>[];
  final owners = <DeviceOutputOwner>[];
  late final StreamController<DeviceOutputControlState> states;
  bool deferCancel = false;
  void Function()? onCancel;
  Completer<void>? releaseBarrier;
  int watchCalls = 0;
  final targets = <({String id, int session, String requestId})>[];
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId,
      required int connectionSessionId, required DeviceOutputOwner owner, required String requestId}) {
    owners.add(owner);
    targets.add((id: logicalDeviceId, session: connectionSessionId, requestId: requestId));
    final request = _Request(cancelResult: deferCancel ? Completer<DeviceOutputCancelResult>() : null,
      onCancel: () => onCancel?.call());
    requests.add(request);
    return request;
  }
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async {
    releases.add(grant);
    if (releaseBarrier != null) await releaseBarrier!.future;
  }
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) {
    watchCalls++;
    if (independentObservations && watchCalls > 1) {
      recoveryStates = StreamController<DeviceOutputControlState>(sync: true);
      return recoveryStates!.stream;
    }
    return states.stream;
  }
}

final class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

void main() {
  const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
  const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
  const available = DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio);
  final capability = UnityDeviceCapabilitySnapshot(
    logicalDeviceId: 'a', connectionSessionId: 1, capabilityVersion: 1,
    supportedChannels: const {WaveformChannel.swing},
  );

  test('bridge.preparation.identity.unique-per-visit-and-exact-session', () {
    fakeAsync((time) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final coordinator = DevicePreparationCoordinator(actions: actions,
        cleanupTracker: tracker, nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final first = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      time.elapse(const Duration(seconds: 2));
      final repeated = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      final nextSession = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 2);
      const nextVisit = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      final nextEntry = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 1);
      expect(repeated, same(first));
      expect(first.deadlineMs, 10000);
      expect(nextSession.deadlineMs, 12000);
      expect(nextEntry.deadlineMs, 12000);
      expect({first.sequence, nextSession.sequence, nextEntry.sequence}, hasLength(3));
      coordinator.cancelVisit(visit);
      coordinator.cancelVisit(nextVisit);
      tracker.dispose();
    });
  });

  test('bridge.preparation.delayed-timer.refuses-expired-request', () {
    fakeAsync((time) {
      var now = 0;
      final queued = <void Function()>[];
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => now, onChanged: () {}, dispatch: queued.add);
      final coordinator = DevicePreparationCoordinator(actions: actions,
        cleanupTracker: tracker, nowMs: () => now, onEvent: events.add);
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      time.elapse(const Duration(seconds: 10));
      expect(queued, hasLength(1));
      now = 10000;
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      expect(actions.requests, isEmpty);
      expect(events.whereType<DevicePreparationTimeout>().single.identity, same(identity));
      queued.removeAt(0)();
      expect(events.whereType<DevicePreparationTimeout>(), hasLength(1));
      tracker.dispose();
    });
  });

  test('bridge.preparation.output-stopping.reuses-original-request', () {
    fakeAsync((async) {
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: events.add,
      );
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      async.elapse(const Duration(seconds: 3));
      coordinator.observeFacts(identity: identity, capability: capability,
        target: const DeviceTargetUnavailable(DeviceTargetUnavailableReason.outputStopping));
      expect(actions.requests, isEmpty);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      coordinator.observeFacts(identity: identity, capability: capability,
        target: const DeviceTargetUnavailable(DeviceTargetUnavailableReason.outputStopping));
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      expect(actions.requests, hasLength(1));
      expect(actions.owners, [DeviceOutputOwner.story]);
      expect(actions.targets.single.id, 'a');
      expect(actions.targets.single.session, 1);
      expect(actions.targets.single.requestId, 'unity-device-${identity.sequence}');
      expect(coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1), same(identity));
      expect(identity.deadlineMs, 10000);
      async.elapse(const Duration(seconds: 7));
      expect(events.whereType<DevicePreparationTimeout>(), hasLength(1));
      expect(actions.requests.single.cancellations, 1);
    });
  });

  test('bridge.preparation.deadline.late-grant-is-released', () {
    fakeAsync((async) {
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: events.add,
      );
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      async.elapse(const Duration(seconds: 10));
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.single.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      expect(actions.releases, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(events.whereType<DevicePreparationTimeout>(), hasLength(1));
      expect(events.whereType<DevicePreparationResult>(), isEmpty);
      expect(actions.releases, [grant]);
      expect(coordinator.confirm(identity), isFalse);
    });
  });

  test('bridge.preparation.timeout.enters-shared-reducer', () {
    fakeAsync((async) {
      final actions = _Actions();
      var reducing = false;
      var dispatched = 0;
      final events = <DevicePreparationEvent>[];
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {},
        dispatch: (callback) {
          expect(reducing, isFalse);
          reducing = true;
          dispatched++;
          try { callback(); } finally { reducing = false; }
        });
      final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (event) {
          expect(reducing, isTrue);
          events.add(event);
        });
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      async.elapse(const Duration(seconds: 10));
      expect(events.whereType<DevicePreparationTimeout>(), hasLength(1));
      expect(dispatched, greaterThan(0));
      tracker.dispose();
    });
  });

  test('bridge.preparation.facts.rejects-different-session', () {
    fakeAsync((async) {
      final actions = _Actions();
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {},
      );
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      final other = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 2,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      coordinator.observeFacts(identity: identity, capability: other, target: available);
      expect(actions.requests, isEmpty);
      async.elapse(const Duration(seconds: 10));
    });
  });

  test('bridge.preparation.confirmation.retains-original-deadline', () {
    fakeAsync((async) {
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: events.add,
      );
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      async.elapse(const Duration(seconds: 9));
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.single.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      expect(events.whereType<DevicePreparationResult>(), hasLength(1));
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      async.elapse(const Duration(seconds: 1));
      expect(events.whereType<DevicePreparationTimeout>(), hasLength(1));
      expect(actions.releases, [grant]);
      expect(coordinator.confirm(identity), isFalse);
    });
  });

  test('bridge.preparation.sessions.prepare-independently', () {
    fakeAsync((async) {
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: events.add,
      );
      final first = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      final second = coordinator.register(visit: visit, logicalDeviceId: 'b', connectionSessionId: 2);
      final otherCapability = UnityDeviceCapabilitySnapshot(
        logicalDeviceId: 'b', connectionSessionId: 2, capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.vibration},
      );
      const otherTarget = DeviceSignalControlTarget(logicalDeviceId: 'b', connectionSessionId: 2);
      coordinator.observeFacts(identity: first, capability: capability, target: available);
      coordinator.observeFacts(identity: second, capability: otherCapability,
        target: const DeviceTargetAvailable(target: otherTarget, product: OmaoProductId.omaoMio));
      expect(actions.requests, hasLength(2));
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: otherTarget,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.last.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      expect(events.whereType<DevicePreparationResult>().single.identity, same(second));
      expect(coordinator.confirm(second), isTrue);
      async.elapse(const Duration(seconds: 10));
      expect(events.whereType<DevicePreparationTimeout>().single.identity, same(first));
      expect(actions.requests.first.cancellations, 1);
      expect(actions.releases, isEmpty);
    });
  });

  test('bridge.preparation.foreign-grant.rejects-without-release', () {
    fakeAsync((async) {
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: events.add,
      );
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      final foreign = DeviceOutputGrant.internal(
        id: DeviceOutputGrantId(), target: target, owner: DeviceOutputOwner.preset, output: _Output(),
      );
      actions.requests.single.completer.complete(DeviceOutputGranted(foreign));
      async.flushMicrotasks();
      expect(events.whereType<DevicePreparationFailure>(), hasLength(1));
      expect(events.whereType<DevicePreparationResult>(), isEmpty);
      expect(actions.releases, isEmpty);
      expect(coordinator.confirm(identity), isFalse);
    });
  });

  test('bridge.preparation.cancel.late-grant-released-once', () {
    fakeAsync((async) {
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: events.add,
      );
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      expect(coordinator.cancel(identity), isTrue);
      expect(coordinator.cancel(identity), isFalse);
      expect(actions.requests.single.cancellations, 1);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.single.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      expect(actions.releases, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      async.elapse(const Duration(seconds: 10));
      expect(events.whereType<DevicePreparationCancelled>(), hasLength(1));
      expect(events.whereType<DevicePreparationResult>(), isEmpty);
      expect(events.whereType<DevicePreparationTimeout>(), isEmpty);
      expect(actions.releases, [grant]);
    });
  });

  test('bridge.preparation.cancel-visit.preserves-new-visit', () {
    fakeAsync((async) {
      final actions = _Actions();
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {},
      );
      const nextVisit = UnityDeviceVisit(sessionGeneration: 2, token: 2);
      final old = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      final current = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: old, capability: capability, target: available);
      coordinator.observeFacts(identity: current, capability: capability, target: available);
      expect(actions.requests, hasLength(1));
      coordinator.cancelVisit(visit);
      expect(actions.requests.first.cancellations, 1);
      coordinator.observeFacts(identity: current, capability: capability, target: available);
      expect(actions.requests, hasLength(1));
      actions.requests.first.completer.complete(const DeviceOutputCancelled());
      async.flushMicrotasks();
      coordinator.observeFacts(identity: current, capability: capability, target: available);
      expect(actions.requests, hasLength(2));
      expect(actions.requests.last.cancellations, 0);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.last.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      expect(coordinator.confirm(current), isTrue);
      expect(actions.releases, isEmpty);
    });
  });

  test('bridge.preparation.request-failure.is-terminal', () {
    fakeAsync((async) {
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: events.add,
      );
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      actions.requests.single.completer.completeError(StateError('request failed'));
      async.flushMicrotasks();
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      async.elapse(const Duration(seconds: 10));
      expect(actions.requests, hasLength(1));
      expect(events.whereType<DevicePreparationFailure>(), hasLength(1));
      expect(events.whereType<DevicePreparationTimeout>(), isEmpty);
    });
  });

  test('bridge.preparation.termination.reduces-before-device-cancel', () {
    for (final timeout in [false, true]) {
      fakeAsync((time) {
        final actions = _Actions();
        final events = <DevicePreparationEvent>[];
        final tracker = DeviceCleanupTracker(actions: actions,
          nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
        final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
          nowMs: () => time.elapsed.inMilliseconds, onEvent: events.add);
        final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
        coordinator.observeFacts(identity: identity, capability: capability, target: available);
        bool? pendingDuringCancel;
        DevicePreparationEvent? eventDuringCancel;
        actions.onCancel = () {
          pendingDuringCancel = coordinator.isPending(identity);
          if (events.length == 1) eventDuringCancel = events.single;
        };
        if (timeout) {
          time.elapse(const Duration(seconds: 10));
        } else {
          coordinator.cancel(identity);
        }
        expect(actions.requests.single.cancellations, 1);
        expect(pendingDuringCancel, isFalse);
        expect(eventDuringCancel, timeout ? isA<DevicePreparationTimeout>() : isA<DevicePreparationCancelled>());
        expect(eventDuringCancel!.identity, same(identity));
        time.flushMicrotasks();
        tracker.dispose();
      });
    }
  });

  test('bridge.preparation.termination.blocks-reentrant-replacement', () {
    fakeAsync((time) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      late DevicePreparationCoordinator coordinator;
      int? requestCountDuringEvent;
      const nextVisit = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (event) {
          if (event is! DevicePreparationCancelled) return;
          final replacement = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 1);
          coordinator.observeFacts(identity: replacement, capability: capability, target: available);
          requestCountDuringEvent = actions.requests.length;
        });
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      coordinator.cancel(identity);
      expect(requestCountDuringEvent, 1);
      expect(actions.requests.single.cancellations, 1);
      coordinator.cancelVisit(nextVisit);
      time.flushMicrotasks();
      tracker.dispose();
    });
  });

  test('bridge.preparation.cancel-unconfirmed.releases-original-grant', () {
    fakeAsync((async) {
      final actions = _Actions();
      final events = <DevicePreparationEvent>[];
      final coordinator = DevicePreparationCoordinator(
        actions: actions, cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}), nowMs: () => async.elapsed.inMilliseconds, onEvent: events.add,
      );
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.single.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      expect(events.whereType<DevicePreparationResult>(), hasLength(1));
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(coordinator.cancel(identity), isTrue);
      expect(coordinator.cancel(identity), isFalse);
      async.flushMicrotasks();
      expect(actions.releases, [grant]);
      expect(actions.requests.single.cancellations, 0);
      expect(coordinator.confirm(identity), isFalse);
    });
  });

  test('bridge.preparation.late-grant.waits-for-authoritative-state', () {
    for (final scenario in ['missing', 'transitioning', 'active', 'replaced']) {
      fakeAsync((time) {
        final actions = _Actions();
        final tracker = DeviceCleanupTracker(actions: actions,
          nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
        final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
          nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
        final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
        coordinator.observeFacts(identity: identity, capability: capability, target: available);
        coordinator.cancelVisit(visit);
        final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
          owner: DeviceOutputOwner.story, output: _Output());
        actions.requests.single.completer.complete(DeviceOutputGranted(grant));
        time.flushMicrotasks();
        final record = coordinator.grantLedger.grants.single;
        expect(record.grant, same(grant), reason: scenario);
        expect(record.routeEnded, isTrue, reason: scenario);
        expect(actions.releases, isEmpty, reason: scenario);
        if (scenario == 'transitioning') {
          actions.states.add(const DeviceOutputControlState.transitioning(target, revision: 1));
          expect(record.bindingEnded, isFalse);
          expect(actions.releases, isEmpty);
        } else if (scenario == 'active') {
          actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
          expect(actions.releases, [same(grant)]);
        } else if (scenario == 'replaced') {
          final replacement = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
            owner: DeviceOutputOwner.preset, output: _Output());
          actions.states.add(DeviceOutputControlState.granted(replacement, revision: 1));
          expect(record.bindingEnded, isTrue);
          expect(actions.releases, isEmpty);
        }
        expect(coordinator.confirm(identity), isFalse);
        tracker.dispose();
        unawaited(actions.states.close());
      });
    }
  });

  test('bridge.preparation.exit.cleans-confirmed-and-pending-grants', () {
    fakeAsync((time) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      const secondTarget = DeviceSignalControlTarget(logicalDeviceId: 'b', connectionSessionId: 2);
      final secondCapability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'b', connectionSessionId: 2,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      final first = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      final second = coordinator.register(visit: visit, logicalDeviceId: 'b', connectionSessionId: 2);
      coordinator.observeFacts(identity: first, capability: capability, target: available);
      coordinator.observeFacts(identity: second, capability: secondCapability,
        target: const DeviceTargetAvailable(target: secondTarget, product: OmaoProductId.omaoMio));
      final firstGrant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests[0].completer.complete(DeviceOutputGranted(firstGrant));
      time.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(firstGrant, revision: 1));
      expect(coordinator.confirm(first), isTrue);
      coordinator.cancelVisit(visit);
      expect(actions.releases, [same(firstGrant)]);
      expect(actions.requests[1].cancellations, 1);
      final late = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: secondTarget,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests[1].completer.complete(DeviceOutputGranted(late));
      time.flushMicrotasks();
      expect(actions.releases, hasLength(1));
      actions.states.add(DeviceOutputControlState.granted(late, revision: 1));
      expect(actions.releases, [same(firstGrant), same(late)]);
      coordinator.cancelVisit(visit);
      expect(actions.releases, hasLength(2));
      expect(coordinator.grantLedger.grants, hasLength(2));
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.cleanup-unknown.blocks-same-session-only', () {
    fakeAsync((time) {
      const nextVisit = UnityDeviceVisit(sessionGeneration: 2, token: 2);
      const replacementTarget = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2);
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final old = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: old, capability: capability, target: available);
      coordinator.cancelVisit(visit);
      final oldGrant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.first.completer.complete(DeviceOutputGranted(oldGrant));
      time.flushMicrotasks();
      final next = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: next, capability: capability, target: available);
      expect(actions.requests, hasLength(1));
      final replacement = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 2);
      final replacementCapability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 2,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      coordinator.observeFacts(identity: replacement, capability: replacementCapability,
        target: const DeviceTargetAvailable(target: replacementTarget, product: OmaoProductId.omaoMio));
      expect(actions.requests, hasLength(2));
      coordinator.grantLedger.sessionEnded(target);
      expect(coordinator.grantLedger.isIsolated(target), isFalse);
      expect(actions.releases, isEmpty);
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.cancel-timeout.retains-late-grant-responsibility', () {
    fakeAsync((time) {
      final actions = _Actions()..deferCancel = true;
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final identity = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: identity, capability: capability, target: available);
      coordinator.cancelVisit(visit);
      final request = actions.requests.single;
      time.elapse(const Duration(seconds: 2));
      expect(tracker.isIsolated(target), isTrue);
      request.cancelResult!.complete(DeviceOutputCancelResult.alreadyCompleted);
      time.flushMicrotasks();
      expect(tracker.isIsolated(target), isTrue);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      request.completer.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      expect(coordinator.grantLedger.grants.single.grant, same(grant));
      expect(coordinator.grantLedger.isIsolated(target), isTrue);
      expect(actions.releases, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(actions.releases, [same(grant)]);
      actions.states.add(const DeviceOutputControlState.idle(target, revision: 2));
      time.flushMicrotasks();
      expect(tracker.isIsolated(target), isFalse);
      expect(coordinator.grantLedger.isIsolated(target), isFalse);
      expect(request.cancellations, 1);
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.session-replacement.retains-old-release-call', () {
    fakeAsync((time) {
      const nextVisit = UnityDeviceVisit(sessionGeneration: 2, token: 2);
      const replacementTarget = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2);
      final actions = _Actions()..releaseBarrier = Completer<void>();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final old = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: old, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.first.completer.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      coordinator.cancelVisit(visit);
      final oldRecord = coordinator.grantLedger.grants.single;
      expect(actions.releases, [same(grant)]);
      time.elapse(const Duration(seconds: 2));
      expect(oldRecord.cleanupUnknown, isTrue);
      coordinator.grantLedger.sessionEnded(target);
      expect(coordinator.grantLedger.isIsolated(target), isFalse);
      final replacement = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 2);
      final replacementCapability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 2,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      coordinator.observeFacts(identity: replacement, capability: replacementCapability,
        target: const DeviceTargetAvailable(target: replacementTarget, product: OmaoProductId.omaoMio));
      expect(actions.requests, hasLength(2));
      expect(oldRecord.releaseCall, GrantReleaseCall.pending);
      actions.releaseBarrier!.complete();
      time.flushMicrotasks();
      expect(oldRecord.releaseCall, GrantReleaseCall.completed);
      expect(actions.releases, [same(grant)]);
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.observation-failure.shares-recovery-across-visits', () {
    fakeAsync((time) {
      const nextVisit = UnityDeviceVisit(sessionGeneration: 2, token: 2);
      final actions = _Actions(independentObservations: true);
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final old = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: old, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.first.completer.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      actions.states.addError(StateError('lost'));
      coordinator.cancelVisit(visit);
      final next = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: next, capability: capability, target: available);
      expect(actions.requests, hasLength(1));
      expect(actions.releases, isEmpty);
      actions.recoveryCancel.complete();
      time.flushMicrotasks();
      expect(actions.watchCalls, 2);
      actions.recoveryStates!.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(actions.releases, [same(grant)]);
      actions.recoveryStates!.add(const DeviceOutputControlState.idle(target, revision: 2));
      time.flushMicrotasks();
      coordinator.observeFacts(identity: next, capability: capability, target: available);
      expect(actions.requests, hasLength(2));
      expect(actions.watchCalls, 2);
      actions.recoveryStates!.addError(StateError('second failure'));
      time.flushMicrotasks();
      expect(actions.watchCalls, 2);
      expect(coordinator.grantLedger.isIsolated(target), isTrue);
      tracker.dispose();
      unawaited(actions.states.close());
      unawaited(actions.recoveryStates!.close());
    });
  });

  test('bridge.preparation.cancel-race.isolates-old-session-only', () {
    fakeAsync((time) {
      const nextVisit = UnityDeviceVisit(sessionGeneration: 2, token: 2);
      const nextTarget = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2);
      final actions = _Actions()..deferCancel = true;
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final coordinator = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final old = coordinator.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: old, capability: capability, target: available);
      final oldRequest = actions.requests.single;
      coordinator.cancelVisit(visit);
      time.elapse(const Duration(seconds: 2));
      final sameSession = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 1);
      coordinator.observeFacts(identity: sameSession, capability: capability, target: available);
      expect(actions.requests, hasLength(1));
      final newSession = coordinator.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 2);
      final nextCapability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 2,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      coordinator.observeFacts(identity: newSession, capability: nextCapability,
        target: const DeviceTargetAvailable(target: nextTarget, product: OmaoProductId.omaoMio));
      expect(actions.requests, hasLength(2));
      final current = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: nextTarget,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.last.completer.complete(DeviceOutputGranted(current));
      time.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(current, revision: 1));
      expect(coordinator.confirm(newSession), isTrue);
      final late = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      oldRequest.completer.complete(DeviceOutputGranted(late));
      time.flushMicrotasks();
      actions.states.add(const DeviceOutputControlState.transitioning(target, revision: 1));
      expect(actions.releases, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(late, revision: 2));
      expect(actions.releases, [same(late)]);
      expect(coordinator.isConfirmedGrant(newSession, current), isTrue);
      oldRequest.cancelResult!.complete(DeviceOutputCancelResult.alreadyCompleted);
      time.flushMicrotasks();
      expect(actions.releases, hasLength(1));
      expect(oldRequest.cancellations, 1);
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });
}
