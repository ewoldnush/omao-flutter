import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/device_output_executor.dart';
import 'package:omao_app/bridges/unity_device/device_preparation_coordinator.dart';
import 'package:omao_app/bridges/unity_device/device_cleanup_tracker.dart';
import 'package:omao_app/bridges/unity_device/device_ready_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_device_observation.dart';
import 'package:omao_app/bridges/unity_device/unity_ready_installer.dart';
import 'package:omao_app/bridges/unity_device/story_unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_signal.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';

final class _Request implements DeviceOutputRequest {
  final completer = Completer<DeviceOutputGrantResult>();
  @override
  Future<DeviceOutputGrantResult> get result => completer.future;
  @override
  Future<DeviceOutputCancelResult> cancel() async => DeviceOutputCancelResult.cancelled;
}

final class _Actions implements DeviceControlActions {
  final requests = <_Request>[];
  _Request get request => requests.last;
  final states = StreamController<DeviceOutputControlState>.broadcast(sync: true);
  final releases = <DeviceOutputGrant>[];
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId,
      required int connectionSessionId, required DeviceOutputOwner owner, required String requestId}) {
    final next = _Request();
    requests.add(next);
    return next;
  }
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async { releases.add(grant); }
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) => states.stream;
}

final class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

final class _PendingIdleOutput implements DeviceSignalOutput {
  final idle = Completer<DeviceOutputSubmissionResult>();
  int idleCalls = 0;
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() {
    idleCalls++;
    return idle.future;
  }
}

final class _BridgeClock implements UnityDeviceClock {
  @override
  int get elapsedMilliseconds => 0;
}

void main() {
  const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
  const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
  const available = DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio);
  final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
    capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});

  test('bridge.ready.grant.waits-for-active-first-state', () {
    fakeAsync((async) {
      final actions = _Actions();
      final preparations = DevicePreparationCoordinator(actions: actions,
        cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}),
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      var ready = 0;
      var invalidated = 0;
      final coordinator = DeviceReadyCoordinator(actions: actions, preparations: preparations,
        isCurrent: (_, __) => true,
        onReady: (_, __, ___, ____) => ready++, onInvalidated: (_, __) => invalidated++);
      expect(coordinator.watch(identity: identity, grant: grant, capability: capability), isTrue);
      expect(ready, 0);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 2));
      expect(ready, 1);
      actions.states.add(DeviceOutputControlState.revoked(target,
        DeviceOutputRevocationReason.replaced, revision: 1));
      expect(invalidated, 0);
      actions.states.add(DeviceOutputControlState.revoked(target,
        DeviceOutputRevocationReason.replaced, revision: 3));
      expect(invalidated, 1);
      unawaited(actions.states.close());
    });
  });

  test('bridge.ready.foreign-grant.preserves-original-preparation', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability, target: available);
      final actual = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      final foreign = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completer.complete(DeviceOutputGranted(actual));
      async.flushMicrotasks();
      var confirmed = 0;
      final coordinator = DeviceReadyCoordinator(actions: actions, preparations: preparations,
        isCurrent: (_, __) => true,
        onReady: (_, __, ___, ____) => confirmed++, onInvalidated: (_, __) {});
      expect(coordinator.watch(identity: identity, grant: foreign, capability: capability), isFalse);
      expect(preparations.isPendingGrant(identity, actual), isTrue);
      expect(actions.releases, isEmpty);
      expect(coordinator.watch(identity: identity, grant: actual, capability: capability), isTrue);
      actions.states.add(DeviceOutputControlState.granted(actual, revision: 1));
      expect(confirmed, 1);
      expect(preparations.isConfirmedGrant(identity, actual), isTrue);
      coordinator.invalidate(actual);
      unawaited(actions.states.close());
      tracker.dispose();
    });
  });

  test('bridge.ready.installation.requires-first-state-and-sequencer', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _BridgeClock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      bridge.observeDeviceChanges([UnityDeviceObservation(logicalDeviceId: 'a',
        connectionSessionId: 1, capability: capability)]);
      bridge.beginVisit(visit);
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      expect(installer.watch(identity: identity, grant: grant, capability: capability), isTrue);
      expect(bridge.connected, isFalse);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(bridge.connected, isTrue);
      expect(bridge.readyOutputs.single.executor.hasSequencer, isTrue);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 2));
      expect(bridge.readyOutputs.single.revision, 2);
      actions.states.add(DeviceOutputControlState.revoked(target,
        DeviceOutputRevocationReason.replaced, revision: 3));
      expect(bridge.connected, isFalse);
      expect(actions.releases, isEmpty);
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.ready.transitioning.removes-route-and-cleans-reappearing-grant', () {
    fakeAsync((async) {
      final actions = _Actions();
      final preparations = DevicePreparationCoordinator(actions: actions,
        cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}),
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      var lost = 0;
      final coordinator = DeviceReadyCoordinator(actions: actions, preparations: preparations,
        isCurrent: (_, __) => true,
        onReady: (_, __, ___, ____) {}, onInvalidated: (_, __) => lost++);
      coordinator.watch(identity: identity, grant: grant, capability: capability);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      actions.states.add(const DeviceOutputControlState.transitioning(target, revision: 2));
      expect(lost, 1);
      expect(actions.releases, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 3));
      expect(actions.releases, [same(grant)]);
      expect(lost, 1);
      unawaited(actions.states.close());
    });
  });

  test('bridge.ready.ambiguous-transition.revokes-without-proof', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      var invalidated = 0;
      final coordinator = DeviceReadyCoordinator(actions: actions, preparations: preparations,
        isCurrent: (_, __) => true,
        onReady: (_, __, ___, ____) {}, onInvalidated: (_, __) => invalidated++);
      expect(coordinator.watch(identity: identity, grant: grant, capability: capability), isTrue);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      actions.states.add(const DeviceOutputControlState.transitioning(target, revision: 2));
      expect(invalidated, 1);
      expect(preparations.isConfirmedGrant(identity, grant), isTrue);
      unawaited(actions.states.close());
      tracker.dispose();
    });
  });

  test('bridge.ready.late-idle.keeps-old-route-closed', () {
    fakeAsync((time) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _BridgeClock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      bridge.observeDeviceChanges([UnityDeviceObservation(logicalDeviceId: 'a',
        connectionSessionId: 1, capability: capability)]);
      bridge.beginVisit(visit);
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability, target: available);
      final output = _PendingIdleOutput();
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: output);
      actions.request.completer.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      expect(installer.watch(identity: identity, grant: grant, capability: capability), isTrue);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(bridge.connected, isTrue);
      bridge.readyOutputs.single.executor.requestStop(0);
      expect(output.idleCalls, 1);
      final record = preparations.grantLedger.grants.single;
      final originalIdle = record.operations.last;
      expect(originalIdle.pending, isTrue);
      actions.states.add(const DeviceOutputControlState.transitioning(target, revision: 2));
      expect(bridge.connected, isFalse);
      expect(actions.releases, isEmpty);
      time.elapse(const Duration(seconds: 2));
      expect(originalIdle.expired, isTrue);
      expect(originalIdle.pending, isTrue);
      output.idle.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(originalIdle.pending, isFalse);
      expect(bridge.connected, isFalse);
      expect(actions.releases, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 3));
      expect(actions.releases, [same(grant)]);
      expect(bridge.connected, isFalse);
      installer.dispose();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.ready.install-rejection.cleans-confirmed-grant-once', () {
    fakeAsync((time) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: () {});
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completer.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      var invalidated = 0;
      final coordinator = DeviceReadyCoordinator(actions: actions, preparations: preparations,
        isCurrent: (_, __) => true,
        onReady: (_, __, ___, ____) => throw StateError('installation rejected'),
        onInvalidated: (_, __) => invalidated++);
      expect(coordinator.watch(identity: identity, grant: grant, capability: capability), isTrue);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(invalidated, 1);
      expect(preparations.grantLedger.grants.single.routeEnded, isTrue);
      expect(actions.releases, [same(grant)]);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 2));
      expect(actions.releases, hasLength(1));
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.executor.channels.filter-to-idle', () {
    final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
      owner: DeviceOutputOwner.story, output: _Output());
    final executor = DeviceOutputExecutor(grant: grant, capability: capability);
    final unsupportedOnly = UnitySignal.parse({'vibration': 80}, 1)!;
    expect(executor.project(unsupportedOnly), isA<DeviceExecutorIdle>());
    final supported = executor.project(UnitySignal.parse({'swing': 70, 'vibration': 80}, 1)!);
    expect((supported as DeviceExecutorFrame).frame.levels, {WaveformChannel.swing: 70});
    executor.invalidate();
    expect(executor.project(unsupportedOnly), isNull);
  });

  test('bridge.executor.idle.registers-at-receipt-time', () {
    final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
      owner: DeviceOutputOwner.story, output: _Output());
    final executor = DeviceOutputExecutor(grant: grant, capability: capability);
    final idle = executor.project(UnitySignal.parse({'vibration': 80, 'delayMs': 500}, 100)!)
        as DeviceExecutorIdle;
    expect(idle.receivedAtMs, 100);
    expect(idle.epoch, 1);
    expect(executor.pendingIdle, same(idle));
    final frame = executor.project(UnitySignal.parse({'swing': 50, 'delayMs': 20, 'durationMs': 30}, 200)!)
        as DeviceExecutorFrame;
    expect(frame.startAtMs, 220);
    expect(frame.endAtMs, 250);
    expect(frame.frame.delayMs, 0);
    expect(frame.frame.durationMs, isNull);
    expect(executor.pendingIdle, same(idle));
    final second = executor.project(UnitySignal.parse({'swing': 0}, 300)!) as DeviceExecutorIdle;
    expect(second.epoch, 2);
    expect(executor.pendingIdle, same(second));
    executor.invalidate();
    expect(executor.pendingIdle, isNull);
  });

  test('bridge.executor.binding.rejects-mismatched-identity', () {
    final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
      owner: DeviceOutputOwner.story, output: _Output());
    final differentSession = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 2,
      capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
    expect(() => DeviceOutputExecutor(grant: grant, capability: differentSession), throwsArgumentError);
    final foreign = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
      owner: DeviceOutputOwner.preset, output: _Output());
    expect(() => DeviceOutputExecutor(grant: foreign, capability: capability), throwsArgumentError);
  });

  test('bridge.ready.stale-session.rejects-before-install', () {
    fakeAsync((async) {
      final actions = _Actions();
      final preparations = DevicePreparationCoordinator(actions: actions,
        cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}),
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability, target: available);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completer.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      var current = true;
      var ready = 0;
      final coordinator = DeviceReadyCoordinator(actions: actions, preparations: preparations,
        isCurrent: (_, __) => current,
        onReady: (_, __, ___, ____) => ready++, onInvalidated: (_, __) {});
      expect(coordinator.watch(identity: identity, grant: grant, capability: capability), isTrue);
      current = false;
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      async.flushMicrotasks();
      expect(ready, 0);
      expect(actions.releases, [grant]);
      unawaited(actions.states.close());
    });
  });

  test('bridge.ready.old-grant.cannot-remove-new-watch', () {
    fakeAsync((async) {
      final actions = _Actions();
      final preparations = DevicePreparationCoordinator(actions: actions,
        cleanupTracker: DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds, onChanged: () {}),
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      var ready = 0;
      var lost = 0;
      final coordinator = DeviceReadyCoordinator(actions: actions, preparations: preparations,
        isCurrent: (_, __) => true,
        onReady: (_, __, ___, ____) => ready++, onInvalidated: (_, __) => lost++);
      final old = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: old, capability: capability, target: available);
      final oldGrant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.first.completer.complete(DeviceOutputGranted(oldGrant));
      async.flushMicrotasks();
      coordinator.watch(identity: old, grant: oldGrant, capability: capability);
      actions.states.add(DeviceOutputControlState.granted(oldGrant, revision: 1));
      const nextVisit = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      final next = preparations.register(visit: nextVisit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: next, capability: capability, target: available);
      final newGrant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests.last.completer.complete(DeviceOutputGranted(newGrant));
      async.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(newGrant, revision: 2));
      coordinator.watch(identity: next, grant: newGrant, capability: capability);
      expect(lost, 1);
      coordinator.invalidate(oldGrant);
      actions.states.add(DeviceOutputControlState.granted(newGrant, revision: 2));
      expect(ready, 2);
      expect(lost, 1);
      coordinator.invalidate(newGrant);
      expect(lost, 2);
      unawaited(actions.states.close());
    });
  });
}
