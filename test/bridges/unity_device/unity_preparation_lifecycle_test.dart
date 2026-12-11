import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/device_cleanup_tracker.dart';
import 'package:omao_app/bridges/unity_device/device_preparation_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_device_observation.dart';
import 'package:omao_app/bridges/unity_device/unity_preparation_lifecycle.dart';
import 'package:omao_app/bridges/unity_device/unity_ready_installer.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';

final class _Clock implements UnityDeviceClock {
  _Clock(this.now);
  final int Function() now;
  @override
  int get elapsedMilliseconds => now();
}
final class _Request implements DeviceOutputRequest {
  final completion = Completer<DeviceOutputGrantResult>();
  int cancellations = 0;
  @override
  Future<DeviceOutputGrantResult> get result => completion.future;
  @override
  Future<DeviceOutputCancelResult> cancel() async { cancellations++; return DeviceOutputCancelResult.cancelled; }
}
final class _Actions implements DeviceControlActions {
  final requests = <String, _Request>{};
  final released = <DeviceOutputGrant>[];
  final states = StreamController<DeviceOutputControlState>.broadcast(sync: true);
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId, required int connectionSessionId,
      required DeviceOutputOwner owner, required String requestId}) =>
    requests['$logicalDeviceId#$connectionSessionId'] = _Request();
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async { released.add(grant); }
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) => states.stream;
}
final class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async => const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async => const DeviceOutputSubmissionResult.accepted();
}

final class _HangingIdleOutput implements DeviceSignalOutput {
  final idle = Completer<DeviceOutputSubmissionResult>();
  int idleCalls = 0;
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async => const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() { idleCalls++; return idle.future; }
}

void main() {
  test('bridge.preparation.concurrent-timeout.preserves-ready-and-cleans-late-grant', () {
    fakeAsync((time) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => time.elapsed.inMilliseconds,
        onChanged: bridge.observeCleanupChanged, dispatch: bridge.dispatchAsyncEvent);
      bridge.attachCleanupTracker(tracker);
      UnityDeviceObservation observation(String id) => UnityDeviceObservation(logicalDeviceId: id,
        connectionSessionId: 1, capability: UnityDeviceCapabilitySnapshot(logicalDeviceId: id,
          connectionSessionId: 1, capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing}));
      final observations = [observation('a'), observation('b')];
      final facts = [for (final item in observations) UnityPreparationFact(item,
        DeviceTargetAvailable(target: DeviceSignalControlTarget(logicalDeviceId: item.logicalDeviceId,
          connectionSessionId: item.connectionSessionId), product: OmaoProductId.omaoMio))];
      late final UnityPreparationLifecycle lifecycle;
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (event) => lifecycle.handlePreparationEvent(event));
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
        readFacts: () => facts, onRevalidate: installer.revalidate, onDisabled: installer.dispose,
        onGranted: (identity, grant, data) => installer.watch(identity: identity, grant: grant, capability: data.capability!));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.observeDeviceChanges(observations);
      lifecycle.enable();
      bridge.beginVisit(visit);
      expect(actions.requests.keys, containsAll(['a#1', 'b#1']));
      final healthy = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
        target: const DeviceSignalControlTarget(logicalDeviceId: 'b', connectionSessionId: 1),
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests['b#1']!.completion.complete(DeviceOutputGranted(healthy));
      time.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(healthy, revision: 1));
      expect(bridge.readyOutputs.single.grant, same(healthy));
      time.elapse(const Duration(seconds: 10));
      expect(actions.requests['a#1']!.cancellations, 1);
      expect(bridge.readyOutputs.single.grant, same(healthy));
      final late = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
        target: const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1),
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests['a#1']!.completion.complete(DeviceOutputGranted(late));
      time.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.transitioning(late.target, revision: 1));
      expect(actions.released, isEmpty);
      expect(bridge.readyOutputs.single.grant, same(healthy));
      actions.states.add(DeviceOutputControlState.granted(late, revision: 2));
      expect(actions.released, [same(late)]);
      lifecycle.factsChanged();
      expect(actions.requests.keys, hasLength(2));
      expect(bridge.readyOutputs.single.grant, same(healthy));
      lifecycle.disable();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.exit-before-first-state.keeps-original-cleanup', () {
    for (final matchOriginal in [true, false]) {
      fakeAsync((time) {
        final actions = _Actions();
        final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
        final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => time.elapsed.inMilliseconds,
          onChanged: bridge.observeCleanupChanged, dispatch: bridge.dispatchAsyncEvent);
        bridge.attachCleanupTracker(tracker);
        final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
          capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
        final observation = UnityDeviceObservation(logicalDeviceId: 'a', connectionSessionId: 1, capability: capability);
        const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
        late final UnityPreparationLifecycle lifecycle;
        final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
          nowMs: () => time.elapsed.inMilliseconds, onEvent: (event) => lifecycle.handlePreparationEvent(event));
        final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
        lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
          readFacts: () => [UnityPreparationFact(observation,
            const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio))],
          onRevalidate: installer.revalidate, onDisabled: installer.dispose,
          onGranted: (identity, grant, facts) => installer.watch(identity: identity, grant: grant, capability: facts.capability!));
        const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
        bridge.observeDeviceChanges([observation]);
        lifecycle.enable();
        bridge.beginVisit(visit);
        final original = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
          owner: DeviceOutputOwner.story, output: _Output());
        actions.requests['a#1']!.completion.complete(DeviceOutputGranted(original));
        time.flushMicrotasks();
        expect(bridge.readyOutputs, isEmpty);
        bridge.endVisit(visit);
        expect(actions.released, isEmpty);
        final observed = matchOriginal ? original : DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
          target: target, owner: DeviceOutputOwner.preset, output: _Output());
        actions.states.add(DeviceOutputControlState.granted(observed, revision: 1));
        expect(actions.released, matchOriginal ? [same(original)] : isEmpty);
        expect(tracker.grantLedger.grants.single.bindingEnded, !matchOriginal);
        expect(bridge.readyOutputs, isEmpty);
        expect(bridge.playbackEnabled, isFalse);
        lifecycle.disable();
        tracker.dispose();
        unawaited(actions.states.close());
      });
    }
  });

  test('bridge.preparation.late-first-state.cannot-beat-absolute-deadline', () {
    fakeAsync((time) {
      var now = 0;
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock(() => now));
      final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => now,
        onChanged: bridge.observeCleanupChanged, dispatch: bridge.dispatchAsyncEvent);
      bridge.attachCleanupTracker(tracker);
      final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      final observation = UnityDeviceObservation(logicalDeviceId: 'a', connectionSessionId: 1, capability: capability);
      const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      final events = <DevicePreparationEvent>[];
      late final UnityPreparationLifecycle lifecycle;
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => now, onEvent: (event) { events.add(event); lifecycle.handlePreparationEvent(event); });
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
        readFacts: () => [UnityPreparationFact(observation,
          const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio))],
        onRevalidate: installer.revalidate, onDisabled: installer.dispose,
        onGranted: (identity, grant, facts) => installer.watch(identity: identity, grant: grant, capability: facts.capability!));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.observeDeviceChanges([observation]);
      lifecycle.enable();
      bridge.beginVisit(visit);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests['a#1']!.completion.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      expect(bridge.readyOutputs, isEmpty);
      now = 10000; // Do not execute the scheduled preparation timer.
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(events.whereType<DevicePreparationTimeout>(), hasLength(1));
      expect(bridge.readyOutputs, isEmpty);
      expect(actions.released, [same(grant)]);
      lifecycle.factsChanged();
      expect(actions.requests, hasLength(1));
      lifecycle.disable();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.transitioning-idle.keeps-cleanup-without-ready', () {
    fakeAsync((time) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => time.elapsed.inMilliseconds,
        onChanged: bridge.observeCleanupChanged, dispatch: bridge.dispatchAsyncEvent);
      bridge.attachCleanupTracker(tracker);
      final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      final observation = UnityDeviceObservation(logicalDeviceId: 'a', connectionSessionId: 1, capability: capability);
      const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      late final UnityPreparationLifecycle lifecycle;
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (event) => lifecycle.handlePreparationEvent(event));
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
        readFacts: () => [UnityPreparationFact(observation,
          const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio))],
        onRevalidate: installer.revalidate, onDisabled: installer.dispose,
        onGranted: (identity, grant, facts) => installer.watch(identity: identity, grant: grant, capability: facts.capability!));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.observeDeviceChanges([observation]);
      lifecycle.enable();
      bridge.beginVisit(visit);
      final output = _HangingIdleOutput();
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: output);
      actions.requests['a#1']!.completion.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(bridge.readyOutputs.single.grant, same(grant));
      bridge.readyOutputs.single.executor.requestStop(0);
      expect(output.idleCalls, 1);
      actions.states.add(const DeviceOutputControlState.transitioning(target, revision: 2));
      expect(bridge.readyOutputs, isEmpty);
      expect(actions.released, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(actions.released, isEmpty); // Delayed older revision is not authority.
      time.elapse(const Duration(seconds: 2));
      final record = tracker.grantLedger.grants.single;
      expect(record.cleanupUnknown, isTrue);
      expect(record.operations.any((operation) => operation.pending), isTrue);
      expect(actions.released, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 3));
      expect(actions.released, [same(grant)]);
      output.idle.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(bridge.readyOutputs, isEmpty);
      expect(actions.released, hasLength(1));
      lifecycle.disable();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.old-observation.cannot-remove-new-session-ready', () {
    fakeAsync((time) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final queued = <void Function()>[];
      void drain() { while (queued.isNotEmpty) { queued.removeAt(0)(); } }
      final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => time.elapsed.inMilliseconds,
        onChanged: bridge.observeCleanupChanged, dispatch: queued.add);
      bridge.attachCleanupTracker(tracker);
      UnityDeviceObservation observation(int session) => UnityDeviceObservation(logicalDeviceId: 'a',
        connectionSessionId: session, capability: UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a',
          connectionSessionId: session, capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing}));
      UnityPreparationFact fact(UnityDeviceObservation value) => UnityPreparationFact(value,
        DeviceTargetAvailable(target: DeviceSignalControlTarget(logicalDeviceId: 'a',
          connectionSessionId: value.connectionSessionId), product: OmaoProductId.omaoMio));
      var current = observation(1);
      late final UnityPreparationLifecycle lifecycle;
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (event) => lifecycle.handlePreparationEvent(event));
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
        readFacts: () => [fact(current)], onRevalidate: installer.revalidate, onDisabled: installer.dispose,
        onGranted: (identity, grant, facts) => installer.watch(identity: identity, grant: grant, capability: facts.capability!));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.observeDeviceChanges([current]);
      lifecycle.enable();
      bridge.beginVisit(visit);
      const oldTarget = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      final oldGrant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: oldTarget,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests['a#1']!.completion.complete(DeviceOutputGranted(oldGrant));
      time.flushMicrotasks();
      drain();
      actions.states.add(DeviceOutputControlState.granted(oldGrant, revision: 1));
      drain();
      expect(bridge.readyOutputs.single.grant, same(oldGrant));
      actions.states.add(const DeviceOutputControlState.revoked(oldTarget,
        DeviceOutputRevocationReason.connectionLost, revision: 2));
      final delayed = List<void Function()>.of(queued);
      queued.clear();
      expect(delayed, isNotEmpty);
      tracker.grantLedger.sessionEnded(oldTarget);
      current = observation(2);
      bridge.observeDeviceChanges([current]);
      final next = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
        target: const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2),
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests['a#2']!.completion.complete(DeviceOutputGranted(next));
      time.flushMicrotasks();
      drain();
      actions.states.add(DeviceOutputControlState.granted(next, revision: 1));
      drain();
      expect(bridge.readyOutputs.single.grant, same(next));
      for (final callback in delayed) { callback(); }
      drain();
      expect(bridge.readyOutputs.single.grant, same(next));
      expect(actions.released, isEmpty);
      lifecycle.disable();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });
  test('bridge.preparation.activation.uses-public-authorization-facts', () {
    final actions = _Actions();
    final bridge = UnityDeviceBridge(clock: _Clock(() => 0));
    final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => 0, onChanged: () {});
    final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
      nowMs: () => 0, onEvent: (_) {});
    final lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
      readFacts: () => [], onGranted: (_, __, ___) {});
    lifecycle.enable();
    expect(lifecycle.enabled, isTrue);
    expect(actions.requests, isEmpty);
    tracker.dispose();
    unawaited(actions.states.close());
  });

  test('bridge.preparation.lifecycle.preserves-deadlines-and-cleans-old-session', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds,
        onChanged: bridge.observeCleanupChanged, dispatch: bridge.dispatchAsyncEvent);
      bridge.attachCleanupTracker(tracker);
      late final UnityPreparationLifecycle lifecycle;
      late final DevicePreparationCoordinator preparations;
      preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (event) => lifecycle.handlePreparationEvent(event));
      final granted = <DevicePreparationIdentity>[];
      UnityDeviceObservation observation(String id, int session, {bool capabilityReady = true}) =>
        UnityDeviceObservation(logicalDeviceId: id, connectionSessionId: session,
          capability: capabilityReady ? UnityDeviceCapabilitySnapshot(logicalDeviceId: id,
            connectionSessionId: session, capabilityVersion: 1,
            supportedChannels: const {WaveformChannel.swing}) : null);
      UnityPreparationFact fact(UnityDeviceObservation value) => UnityPreparationFact(value,
        DeviceTargetAvailable(target: DeviceSignalControlTarget(logicalDeviceId: value.logicalDeviceId,
          connectionSessionId: value.connectionSessionId), product: OmaoProductId.omaoMio));
      var facts = [fact(observation('a', 1, capabilityReady: false)), fact(observation('b', 1))];
      lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
        readFacts: () => facts, onGranted: (identity, _, __) => granted.add(identity));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.observeDeviceChanges(facts.map((value) => value.observation).toList());
      bridge.beginVisit(visit);
      expect(actions.requests, isEmpty); // disabled while legacy Story owns output
      lifecycle.enable();
      expect(lifecycle.trackedCount, 2);
      expect(actions.requests.keys, ['b#1']);
      final oldB = preparations.register(visit: visit, logicalDeviceId: 'b', connectionSessionId: 1);
      async.elapse(const Duration(seconds: 2));
      bridge.nextStory(visit);
      expect(preparations.register(visit: visit, logicalDeviceId: 'b', connectionSessionId: 1), same(oldB));
      expect(oldB.deadlineMs, 10000);
      facts = [fact(observation('a', 1)), fact(observation('b', 2))];
      bridge.observeDeviceChanges(facts.map((value) => value.observation).toList());
      expect(actions.requests['b#1']!.cancellations, 1);
      expect(actions.requests.keys, containsAll(['a#1', 'b#1', 'b#2']));
      final oldGrant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
        target: const DeviceSignalControlTarget(logicalDeviceId: 'b', connectionSessionId: 1),
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests['b#1']!.completion.complete(DeviceOutputGranted(oldGrant));
      async.flushMicrotasks();
      expect(actions.released, isEmpty);
      expect(tracker.grantLedger.grants.single.grant, same(oldGrant));
      expect(tracker.grantLedger.grants.single.cleanupRequested, isTrue);
      expect(granted, isEmpty);
      bridge.endVisit(visit);
      expect(actions.requests['a#1']!.cancellations, 1);
      expect(actions.requests['b#2']!.cancellations, 1);
      expect(bridge.readyOutputs, isEmpty);
      lifecycle.disable();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.grant.confirms-before-ready-and-cleans-on-exit', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => async.elapsed.inMilliseconds,
        onChanged: bridge.observeCleanupChanged, dispatch: bridge.dispatchAsyncEvent);
      bridge.attachCleanupTracker(tracker);
      late final UnityPreparationLifecycle lifecycle;
      late final DevicePreparationCoordinator preparations;
      preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (event) => lifecycle.handlePreparationEvent(event));
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      final observation = UnityDeviceObservation(logicalDeviceId: 'a', connectionSessionId: 1,
        capability: capability);
      const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
        readFacts: () => [UnityPreparationFact(observation, const DeviceTargetAvailable(
          target: target, product: OmaoProductId.omaoMio))],
        onRevalidate: installer.revalidate, onDisabled: installer.dispose,
        onGranted: (identity, grant, facts) {
          expect(installer.watch(identity: identity, grant: grant, capability: facts.capability!), isTrue);
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.observeDeviceChanges([observation]);
      lifecycle.enable();
      bridge.beginVisit(visit);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.requests['a#1']!.completion.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      expect(bridge.connected, isFalse);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(bridge.connected, isTrue);
      expect(bridge.readyOutputs.single.grant, same(grant));
      expect(bridge.readyOutputs.single.executor.hasSequencer, isTrue);
      bridge.endVisit(visit);
      async.flushMicrotasks();
      expect(bridge.connected, isFalse);
      expect(actions.released, [grant]);
      lifecycle.disable();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });
}
