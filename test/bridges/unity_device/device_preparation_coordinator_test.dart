import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/device_preparation_coordinator.dart';
import 'package:omao_app/bridges/unity_device/device_cleanup_tracker.dart';
import 'package:omao_app/bridges/unity_device/story_unity_device_bridge.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';

final class _Request implements DeviceOutputRequest {
  final completer = Completer<DeviceOutputGrantResult>();
  int cancellations = 0;
  @override
  Future<DeviceOutputGrantResult> get result => completer.future;
  @override
  Future<DeviceOutputCancelResult> cancel() async {
    cancellations++;
    return DeviceOutputCancelResult.cancelled;
  }
}

final class _Actions implements DeviceControlActions {
  final requests = <_Request>[];
  final releases = <DeviceOutputGrant>[];
  final owners = <DeviceOutputOwner>[];
  final targets = <({String id, int session, String requestId})>[];
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId,
      required int connectionSessionId, required DeviceOutputOwner owner, required String requestId}) {
    owners.add(owner);
    targets.add((id: logicalDeviceId, session: connectionSessionId, requestId: requestId));
    final request = _Request();
    requests.add(request);
    return request;
  }
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async => releases.add(grant);
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) => const Stream.empty();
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
      expect(coordinator.cancel(identity), isTrue);
      expect(coordinator.cancel(identity), isFalse);
      async.flushMicrotasks();
      expect(actions.releases, [grant]);
      expect(actions.requests.single.cancellations, 0);
      expect(coordinator.confirm(identity), isFalse);
    });
  });
}
