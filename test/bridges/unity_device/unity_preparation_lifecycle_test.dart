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

void main() {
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
      expect(actions.released, [oldGrant]);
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
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations,
        isOwnIdleStopping: (_, __) => false);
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
