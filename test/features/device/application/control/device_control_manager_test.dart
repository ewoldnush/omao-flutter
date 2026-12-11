import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/device_cleanup_tracker.dart';
import 'package:omao_app/bridges/unity_device/device_grant_ledger.dart';
import 'package:omao_app/bridges/unity_device/device_preparation_coordinator.dart';
import 'package:omao_app/bridges/unity_device/device_ready_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_device_observation.dart';
import 'package:omao_app/bridges/unity_device/unity_preparation_lifecycle.dart';
import 'package:omao_app/bridges/unity_device/unity_ready_installer.dart';
import 'package:omao_app/bridges/unity_device/story_unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/device_output_dispatch.dart' as unity;
import 'package:omao_app/bridges/unity_device/device_output_executor.dart';
import 'package:omao_app/bridges/unity_device/device_output_sequencer.dart';
import 'package:omao_app/bridges/unity_device/unity_output_binding.dart';
import 'package:omao_app/bridges/unity_device/unity_signal.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_output_stop_registry.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_manager.dart';
import 'package:omao_app/features/device/application/control/device_logical_output_adapter.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';

void main() {
  test('bridge.preparation-manager.ready-idle-takeover.preserves-exact-ownership', () async {
    final idleStarted = Completer<void>();
    final idleDone = Completer<DeviceOutputStopResult>();
    final takeoverStarted = Completer<void>();
    final takeoverDone = Completer<DeviceOutputStopResult>();
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(stop: (_, reason) {
      if (reason == DeviceOutputStopReason.idleRequested) {
        if (!idleStarted.isCompleted) idleStarted.complete();
        return idleDone.future;
      }
      if (reason == DeviceOutputStopReason.ownerPreempted) {
        if (!takeoverStarted.isCompleted) takeoverStarted.complete();
        return takeoverDone.future;
      }
      return Future.value(const DeviceOutputStopSucceeded());
    }));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final actions = _ManagerBridgeActions(manager);
    final bridge = UnityDeviceBridge(clock: StopwatchUnityDeviceClock());
    final tracker = DeviceCleanupTracker(actions: actions,
      nowMs: () => bridge.clock.elapsedMilliseconds, onChanged: bridge.observeCleanupChanged,
      dispatch: bridge.dispatchAsyncEvent);
    bridge.attachCleanupTracker(tracker);
    final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId, capabilityVersion: 1,
      supportedChannels: const {WaveformChannel.swing});
    final observation = UnityDeviceObservation(logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId, capability: capability);
    late final UnityPreparationLifecycle lifecycle;
    final installed = Completer<void>();
    final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
      nowMs: () => bridge.clock.elapsedMilliseconds, onEvent: (event) => lifecycle.handlePreparationEvent(event));
    final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations,
      onReadyInstalled: () { if (!installed.isCompleted) installed.complete(); });
    lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
      readFacts: () => [UnityPreparationFact(observation,
        DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio))],
      onRevalidate: installer.revalidate, onDisabled: installer.dispose,
      onGranted: (identity, grant, facts) {
        if (!installer.watch(identity: identity, grant: grant, capability: facts.capability!)) {
          preparations.cancel(identity);
        }
      });
    addTearDown(() { lifecycle.disable(); installer.dispose(); tracker.dispose(); });
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    bridge.observeDeviceChanges([observation]);
    lifecycle.enable();
    bridge.beginVisit(visit);
    await installed.future.timeout(const Duration(seconds: 2));
    final ready = bridge.readyOutputs.single;
    final original = ready.grant;
    expect(manager.stateOf(target).isActive(original), isTrue);
    expect(ready.executor.hasSequencer, isTrue);
    ready.executor.requestStop(bridge.clock.elapsedMilliseconds);
    await idleStarted.future.timeout(const Duration(seconds: 2));
    await _flush();
    expect(bridge.readyOutputs.single.grant, same(original));
    expect(manager.stateOf(target).isActive(original), isTrue);
    idleDone.complete(const DeviceOutputStopSucceeded());
    await _flush();
    expect(ready.executor.pendingIdle, isNull);
    expect(bridge.readyOutputs.single.grant, same(original));
    final handoff = _requestOutput(manager, target: target, owner: DeviceOutputOwner.story);
    await takeoverStarted.future.timeout(const Duration(seconds: 2));
    await _flush();
    expect(bridge.readyOutputs, isEmpty);
    expect(actions.releaseCalls, 0);
    takeoverDone.complete(const DeviceOutputStopSucceeded());
    final replacement = (await handoff as DeviceOutputGranted).grant;
    await _flush();
    expect(manager.stateOf(target).isActive(replacement), isTrue);
    expect(bridge.readyOutputs, isEmpty);
    expect(actions.releaseCalls, 0);
    bridge.endVisit(visit);
    expect(manager.stateOf(target).isActive(replacement), isTrue);
  });

  test('bridge.ready.manager-idle.preserves-matching-authorization', () async {
    final started = Completer<void>();
    final stopped = Completer<DeviceOutputStopResult>();
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(stop: (_, __) {
      if (!started.isCompleted) started.complete();
      return stopped.future;
    }));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final actions = _ManagerBridgeActions(manager);
    final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => 0, onChanged: () {});
    final result = Completer<DeviceOutputGrant>();
    final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
      nowMs: () => 0, onEvent: (event) {
        if (event is DevicePreparationResult && event.result is DeviceOutputGranted) {
          result.complete((event.result as DeviceOutputGranted).grant);
        }
      });
    final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId, capabilityVersion: 1,
      supportedChannels: const {WaveformChannel.swing});
    final identity = preparations.register(visit: const UnityDeviceVisit(sessionGeneration: 1, token: 1),
      logicalDeviceId: target.logicalDeviceId, connectionSessionId: target.connectionSessionId);
    preparations.observeFacts(identity: identity, capability: capability,
      target: DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
    final grant = await result.future;
    var ready = 0;
    var lost = 0;
    final observer = DeviceReadyCoordinator(actions: actions, preparations: preparations,
      isCurrent: (_, __) => true, onReady: (_, __, ___, ____) => ready++,
      onInvalidated: (_, __) => lost++);
    addTearDown(() { observer.dispose(); tracker.dispose(); });
    expect(observer.watch(identity: identity, grant: grant, capability: capability), isTrue);
    await _flush();
    expect(ready, 1);
    final idle = grant.output.submitIdle();
    await started.future;
    await _flush();
    expect(manager.stateOf(target).isActive(grant), isTrue);
    expect(lost, 0);
    stopped.complete(const DeviceOutputStopSucceeded());
    expect((await idle).isAccepted, isTrue);
    await _flush();
    expect(manager.stateOf(target).isActive(grant), isTrue);
    expect(lost, 0);
  });

  test('bridge.ready.manager-takeover.invalidates-old-route-without-release', () async {
    final started = Completer<void>();
    final stopped = Completer<DeviceOutputStopResult>();
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(stop: (_, __) {
      if (!started.isCompleted) started.complete();
      return stopped.future;
    }));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final actions = _ManagerBridgeActions(manager);
    final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => 0, onChanged: () {});
    final result = Completer<DeviceOutputGrant>();
    final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
      nowMs: () => 0, onEvent: (event) {
        if (event is DevicePreparationResult && event.result is DeviceOutputGranted) {
          result.complete((event.result as DeviceOutputGranted).grant);
        }
      });
    final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId, capabilityVersion: 1,
      supportedChannels: const {WaveformChannel.swing});
    final identity = preparations.register(visit: const UnityDeviceVisit(sessionGeneration: 1, token: 1),
      logicalDeviceId: target.logicalDeviceId, connectionSessionId: target.connectionSessionId);
    preparations.observeFacts(identity: identity, capability: capability,
      target: DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
    final grant = await result.future;
    var ready = 0;
    var lost = 0;
    final observer = DeviceReadyCoordinator(actions: actions, preparations: preparations,
      isCurrent: (_, __) => true, onReady: (_, __, ___, ____) => ready++,
      onInvalidated: (_, __) => lost++);
    addTearDown(() { observer.dispose(); tracker.dispose(); });
    expect(observer.watch(identity: identity, grant: grant, capability: capability), isTrue);
    await _flush();
    expect(ready, 1);
    final takeover = _requestOutput(manager, target: target, owner: DeviceOutputOwner.story);
    await started.future;
    await _flush();
    expect(lost, 1);
    expect(actions.releaseCalls, 0);
    stopped.complete(const DeviceOutputStopSucceeded());
    final replacement = (await takeover as DeviceOutputGranted).grant;
    await _flush();
    expect(manager.stateOf(target).isActive(replacement), isTrue);
    expect(ready, 1);
    expect(lost, 1);
    expect(actions.releaseCalls, 0);
  });

  test('bridge.grant-ledger.manager-stop-failure.preserves-safety-lock', () async {
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(
      stop: (_, __) async => const DeviceOutputStopAdapterFailed(),
    ));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant = (await _requestOutput(manager, target: target, owner: DeviceOutputOwner.story)
        as DeviceOutputGranted).grant;
    final actions = _ManagerBridgeActions(manager);
    final ledger = DeviceGrantLedger(actions: actions, nowMs: () => 0, onChanged: () {});
    addTearDown(ledger.dispose);
    final record = ledger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), grant);
    await _flush();
    expect(record.grantObservedRevision, isNotNull);
    ledger.endRoute(grant);
    await _flush();
    expect(actions.releaseCalls, 1);
    expect(record.releaseCall, GrantReleaseCall.completed);
    expect(record.bindingEnded, isTrue);
    expect(manager.stateOf(target).revocationReason, DeviceOutputRevocationReason.safetyStopFailed);
    expect(ledger.isIsolated(target), isTrue);
  });

  test('bridge.grant-ledger.manager-replaced-grant.does-not-release-new-owner', () async {
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(
      stop: (_, __) async => const DeviceOutputStopSucceeded(),
    ));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final old = (await _requestOutput(manager, target: target, owner: DeviceOutputOwner.story)
        as DeviceOutputGranted).grant;
    await manager.releaseOutput(old);
    final current = (await _requestOutput(manager, target: target, owner: DeviceOutputOwner.preset)
        as DeviceOutputGranted).grant;
    final actions = _ManagerBridgeActions(manager);
    final ledger = DeviceGrantLedger(actions: actions, nowMs: () => 0, onChanged: () {});
    addTearDown(ledger.dispose);
    final record = ledger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), old);
    ledger.endRoute(old);
    await _flush();
    expect(record.bindingEnded, isTrue);
    expect(actions.releaseCalls, 0);
    expect(manager.stateOf(target).isActive(current), isTrue);
  });

  test('bridge.grant-ledger.manager-unavailable.ends-binding', () async {
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(
      stop: (_, __) async => const DeviceOutputStopTargetUnavailable(),
    ));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant = (await _requestOutput(manager, target: target, owner: DeviceOutputOwner.story)
        as DeviceOutputGranted).grant;
    final actions = _ManagerBridgeActions(manager);
    final ledger = DeviceGrantLedger(actions: actions, nowMs: () => 0, onChanged: () {});
    addTearDown(ledger.dispose);
    final record = ledger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), grant);
    await _flush();
    ledger.endRoute(grant);
    await _flush();
    expect(actions.releaseCalls, 1);
    expect(record.releaseCall, GrantReleaseCall.completed);
    expect(record.bindingEnded, isTrue);
    expect(manager.stateOf(target).status, DeviceOutputControlStatus.unavailable);
    expect(ledger.isIsolated(target), isFalse);
  });

  test('bridge.grant-ledger.manager-exit.releases-all-exact-grants', () async {
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(
      stop: (_, __) async => const DeviceOutputStopSucceeded(),
    ));
    const targets = [
      DeviceSignalControlTarget(logicalDeviceId: 'device-a', connectionSessionId: 1),
      DeviceSignalControlTarget(logicalDeviceId: 'device-b', connectionSessionId: 1),
    ];
    final actions = _ManagerBridgeActions(manager);
    final ledger = DeviceGrantLedger(actions: actions, nowMs: () => 0, onChanged: () {});
    addTearDown(ledger.dispose);
    final records = <TrackedDeviceGrant>[];
    for (final target in targets) {
      await manager.handleTargetLifecycle(BleOutputTargetReady(BleDeviceOutputTarget(
        logicalDeviceId: target.logicalDeviceId, connectionSessionId: target.connectionSessionId)));
      final grant = (await _requestOutput(manager, target: target, owner: DeviceOutputOwner.story)
          as DeviceOutputGranted).grant;
      records.add(ledger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), grant));
    }
    await _flush();
    for (final record in records) { ledger.endRoute(record.grant); }
    await _flush();
    expect(actions.releaseCalls, 2);
    for (final record in records) {
      expect(record.bindingEnded, isTrue);
      expect(record.releaseCall, GrantReleaseCall.completed);
      expect(ledger.isIsolated(record.grant.target), isFalse);
    }
  });

  test('bridge.grant-ledger.manager-session-end.terminates-old-binding', () async {
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(
      stop: (_, __) async => const DeviceOutputStopSucceeded(),
    ));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant = (await _requestOutput(manager, target: target, owner: DeviceOutputOwner.story)
        as DeviceOutputGranted).grant;
    final actions = _ManagerBridgeActions(manager);
    final ledger = DeviceGrantLedger(actions: actions, nowMs: () => 0, onChanged: () {});
    addTearDown(ledger.dispose);
    final record = ledger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), grant);
    await _flush();
    await manager.handleTargetLifecycle(BleOutputTargetInvalidated(
      _bleTarget(1), BleOutputTargetInvalidationReason.disconnected));
    ledger.sessionEnded(target);
    ledger.endRoute(grant);
    await _flush();
    expect(record.bindingEnded, isTrue);
    expect(actions.releaseCalls, 0);
    expect(ledger.isIsolated(target), isFalse);
  });

  test('bridge.device-manager.idle-barrier.blocks-later-submit', () async {
    final stopStarted = Completer<void>();
    final stopResult = Completer<DeviceOutputStopResult>();
    final firstSubmitted = Completer<void>();
    final secondSubmitted = Completer<void>();
    final thirdSubmitted = Completer<void>();
    final frames = <DeviceSignalFrame>[];
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(
      stop: (_, reason) {
        if (!stopStarted.isCompleted) stopStarted.complete();
        return stopResult.future;
      },
      onSubmit: (_, frame) async {
        frames.add(frame);
        if (frames.length == 1 && !firstSubmitted.isCompleted) firstSubmitted.complete();
        if (frames.length == 2 && !secondSubmitted.isCompleted) secondSubmitted.complete();
        if (frames.length == 3 && !thirdSubmitted.isCompleted) thirdSubmitted.complete();
        return const DeviceOutputAdapterSubmitted();
      },
    ));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant = (await _requestOutput(manager, target: target, owner: DeviceOutputOwner.story)
        as DeviceOutputGranted).grant;
    final executor = DeviceOutputExecutor(grant: grant, capability: UnityDeviceCapabilitySnapshot(
      logicalDeviceId: target.logicalDeviceId, connectionSessionId: target.connectionSessionId,
      capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing},
    ));
    final binding = UnityOutputBinding(playbackGeneration: 1, grant: grant);
    final tracker = DeviceCleanupTracker(actions: _ManagerBridgeActions(manager),
      nowMs: () => 0, onChanged: () {});
    tracker.grantLedger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), grant);
    final sequencer = DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
      nowMs: () => 0, scheduleTimer: (_, __) => _DormantTimer(),
      isCurrent: (_) => manager.stateOf(target).isActive(grant),
      onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (error, _) => fail('$error'));
    addTearDown(() { sequencer.dispose(); tracker.dispose(); });
    unity.DeviceOutputBranch branch(int swing) {
      const receivedAt = 0;
      return unity.DeviceOutputDispatch.capture(
        signal: UnitySignal.parse({'swing': swing}, receivedAt)!,
        snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: receivedAt, bindings: [binding]),
        executors: {grant.id: executor}, isCurrent: (_) => true,
      ).branches.single;
    }
    sequencer.enqueue(branch(10));
    await firstSubmitted.future;
    expect(frames, hasLength(1));
    sequencer.enqueue(branch(15));
    await secondSubmitted.future;
    expect(stopStarted.isCompleted, isFalse);
    sequencer.enqueue(branch(0));
    sequencer.enqueue(branch(20));
    await stopStarted.future;
    await _flush();
    expect(frames, hasLength(2));
    stopResult.complete(const DeviceOutputStopSucceeded());
    await thirdSubmitted.future;
    expect(frames.map((frame) => frame.levelOf(WaveformChannel.swing)), [10, 15, 20]);
    expect(frames.every((frame) => frame.durationMs == null && frame.delayMs == 0), isTrue);
    expect(manager.stateOf(target).isActive(grant), isTrue);
  });

  test('bridge.device-manager.story-window.does-not-create-device-expiry', () async {
    final clock = _FakeClock();
    final submitted = Completer<DeviceSignalFrame>();
    var stops = 0;
    final manager = _createManager(clock: clock, adapterFactory: _RecordingAdapterFactory(
      stop: (_, __) async { stops++; return const DeviceOutputStopSucceeded(); },
      onSubmit: (_, frame) async {
        if (!submitted.isCompleted) submitted.complete(frame);
        return const DeviceOutputAdapterSubmitted();
      },
    ));
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant = (await _requestOutput(manager, target: target, owner: DeviceOutputOwner.story)
      as DeviceOutputGranted).grant;
    final tracker = DeviceCleanupTracker(actions: _ManagerBridgeActions(manager), nowMs: () => 0, onChanged: () {});
    tracker.grantLedger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), grant);
    final executor = DeviceOutputExecutor(grant: grant, capability: UnityDeviceCapabilitySnapshot(
      logicalDeviceId: target.logicalDeviceId, connectionSessionId: target.connectionSessionId,
      capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing}));
    final binding = UnityOutputBinding(playbackGeneration: 1, grant: grant);
    final sequencer = DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
      nowMs: () => 0, scheduleTimer: (_, __) => _DormantTimer(),
      isCurrent: (_) => manager.stateOf(target).isActive(grant), onResult: (_, __) {},
      onIdleRequired: (_) {}, onFailure: (error, _) => fail('$error'));
    addTearDown(() { sequencer.dispose(); tracker.dispose(); });
    final branch = unity.DeviceOutputDispatch.capture(
      signal: UnitySignal.parse({'swing': 30, 'durationMs': 30}, 0)!,
      snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: 0, bindings: [binding]),
      executors: {grant.id: executor}, isCurrent: (_) => true).branches.single;
    sequencer.enqueue(branch);
    final frame = await submitted.future;
    expect(frame.durationMs, isNull);
    expect(frame.delayMs, 0);
    clock.elapse(const Duration(milliseconds: 100));
    await _flush();
    expect(stops, 0);
    expect(manager.stateOf(target).isActive(grant), isTrue);
  });

  test('bridge.device-manager.stalled-idle.preserves-other-device', () async {
    final idleStarted = Completer<void>();
    final idleResult = Completer<DeviceOutputStopResult>();
    final secondSubmitted = Completer<void>();
    final manager = _createManager(adapterFactory: _RecordingAdapterFactory(
      stop: (target, _) {
        if (target.logicalDeviceId == 'a') {
          if (!idleStarted.isCompleted) idleStarted.complete();
          return idleResult.future;
        }
        return Future.value(const DeviceOutputStopSucceeded());
      },
      onSubmit: (target, _) async {
        if (target.logicalDeviceId == 'b' && !secondSubmitted.isCompleted) secondSubmitted.complete();
        return const DeviceOutputAdapterSubmitted();
      },
    ));
    const firstTarget = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
    const secondTarget = DeviceSignalControlTarget(logicalDeviceId: 'b', connectionSessionId: 1);
    for (final target in [firstTarget, secondTarget]) {
      await manager.handleTargetLifecycle(BleOutputTargetReady(BleDeviceOutputTarget(
        logicalDeviceId: target.logicalDeviceId, connectionSessionId: target.connectionSessionId)));
    }
    final first = (await _requestOutput(manager, target: firstTarget, owner: DeviceOutputOwner.story)
      as DeviceOutputGranted).grant;
    final second = (await _requestOutput(manager, target: secondTarget, owner: DeviceOutputOwner.story)
      as DeviceOutputGranted).grant;
    final tracker = DeviceCleanupTracker(actions: _ManagerBridgeActions(manager), nowMs: () => 0, onChanged: () {});
    for (final grant in [first, second]) {
      tracker.grantLedger.register(const UnityDeviceVisit(sessionGeneration: 1, token: 1), grant);
    }
    await _flush();
    DeviceOutputExecutor makeExecutor(DeviceOutputGrant grant) => DeviceOutputExecutor(
      grant: grant, capability: UnityDeviceCapabilitySnapshot(logicalDeviceId: grant.target.logicalDeviceId,
        connectionSessionId: grant.target.connectionSessionId, capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.swing}));
    final firstExecutor = makeExecutor(first);
    final secondExecutor = makeExecutor(second);
    DeviceOutputSequencer makeSequencer(DeviceOutputExecutor executor) => DeviceOutputSequencer(
      executor: executor, cleanupTracker: tracker, nowMs: () => 0,
      scheduleTimer: (_, __) => _DormantTimer(),
      isCurrent: (_) => manager.stateOf(executor.grant.target).isActive(executor.grant),
      onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (error, _) => fail('$error'));
    final firstSequencer = makeSequencer(firstExecutor);
    final secondSequencer = makeSequencer(secondExecutor);
    addTearDown(() { firstSequencer.dispose(); secondSequencer.dispose(); tracker.dispose(); });
    unity.DeviceOutputBranch branch(DeviceOutputExecutor executor, int value) {
      final binding = UnityOutputBinding(playbackGeneration: 1, grant: executor.grant);
      return unity.DeviceOutputDispatch.capture(signal: UnitySignal.parse({'swing': value}, 0)!,
        snapshot: UnityOutputBindingSnapshot(dartReceivedAtMs: 0, bindings: [binding]),
        executors: {executor.grant.id: executor}, isCurrent: (_) => true).branches.single;
    }
    firstSequencer.enqueue(branch(firstExecutor, 0));
    await idleStarted.future;
    secondSequencer.enqueue(branch(secondExecutor, 20));
    await secondSubmitted.future;
    expect(manager.stateOf(secondTarget).isActive(second), isTrue);
    expect(idleResult.isCompleted, isFalse);
    idleResult.complete(const DeviceOutputStopSucceeded());
    await _flush();
    expect(firstExecutor.pendingIdle, isNull);
    expect(manager.stateOf(firstTarget).isActive(first), isTrue);
  });

  test('device.output-api.exposes-cancellable-request-only', () {
    final actions =
        File(
          'lib/features/device/application/control/device_control_actions.dart',
        ).readAsStringSync();
    final manager =
        File(
          'lib/features/device/application/control/device_control_manager.dart',
        ).readAsStringSync();

    expect(actions, contains('DeviceOutputRequest requestOutput'));
    expect(actions, isNot(contains('FutureDeviceOutputRequest')));
    expect(actions, isNot(contains('acquireOutput')));
    expect(manager, contains('Future<DeviceOutputGrantResult> _acquireOutput'));
    expect(
      manager,
      isNot(contains('Future<DeviceOutputGrantResult> acquireOutput')),
    );
  });

  test(
    'device.output-api.removes-legacy-public-symbols-from-production-and-fakes',
    () {
      final legacyAcquire = RegExp(r'(?<!_)acquireOutput\s*\(');
      final sources = [
        ...Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart')),
        File(
          'test/features/controller/application/'
          'controller_preset_output_control_test.dart',
        ),
        File(
          'test/features/resonance/application/'
          'resonance_output_coordinator_test.dart',
        ),
        File('test/features/story/application/story_providers_test.dart'),
      ];

      final legacyMatches = <String>[];
      for (final file in sources) {
        final source = file.readAsStringSync();
        if (source.contains('FutureDeviceOutputRequest') ||
            legacyAcquire.hasMatch(source)) {
          legacyMatches.add(file.path);
        }
      }

      expect(legacyMatches, isEmpty);
    },
  );

  test(
    'device.output-actions.current-session.delegates-request-and-state',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final container = ProviderContainer(
        overrides: [
          deviceControlManagerProvider.overrideWithValue(manager),
          deviceTargetProvider(target.logicalDeviceId).overrideWithValue(
            DeviceTargetAvailable(
              target: target,
              product: OmaoProductId.omaoOne,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final actions = container.read(deviceControlActionsProvider);

      final initial =
          await actions
              .watchOutputState(
                logicalDeviceId: target.logicalDeviceId,
                connectionSessionId: target.connectionSessionId,
              )
              .first;
      expect(initial.status, DeviceOutputControlStatus.idle);

      final result =
          await actions
              .requestOutput(
                logicalDeviceId: target.logicalDeviceId,
                connectionSessionId: target.connectionSessionId,
                owner: DeviceOutputOwner.preset,
                requestId: 'current-session',
              )
              .result;
      expect(result, isA<DeviceOutputGranted>());
    },
  );

  test('device.output-actions.stale-session.completes-rejected', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopSucceeded(),
      ),
    );
    final requested = _target(session: 1);
    final current = _target(session: 2);
    final container = ProviderContainer(
      overrides: [
        deviceControlManagerProvider.overrideWithValue(manager),
        deviceTargetProvider(requested.logicalDeviceId).overrideWithValue(
          DeviceTargetAvailable(
            target: current,
            product: OmaoProductId.omaoOne,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final request = container
        .read(deviceControlActionsProvider)
        .requestOutput(
          logicalDeviceId: requested.logicalDeviceId,
          connectionSessionId: requested.connectionSessionId,
          owner: DeviceOutputOwner.preset,
          requestId: 'stale-session',
        );

    expect(
      await request.result,
      isA<DeviceOutputRejected>().having(
        (result) => result.reason,
        'reason',
        DeviceOutputRejectionReason.targetUnavailable,
      ),
    );
    expect(await request.cancel(), DeviceOutputCancelResult.alreadyCompleted);
  });

  test(
    'device.output-actions.unavailable-session.completes-rejected',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      final container = ProviderContainer(
        overrides: [
          deviceControlManagerProvider.overrideWithValue(manager),
          deviceTargetProvider(target.logicalDeviceId).overrideWithValue(
            const DeviceTargetUnavailable(
              DeviceTargetUnavailableReason.connectionNotReady,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(
        await container
            .read(deviceControlActionsProvider)
            .requestOutput(
              logicalDeviceId: target.logicalDeviceId,
              connectionSessionId: target.connectionSessionId,
              owner: DeviceOutputOwner.preset,
              requestId: 'unavailable-session',
            )
            .result,
        isA<DeviceOutputRejected>().having(
          (result) => result.reason,
          'reason',
          DeviceOutputRejectionReason.targetUnavailable,
        ),
      );
    },
  );

  test(
    'device.output-actions.output-stopping.delegates-to-manager-request',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final container = ProviderContainer(
        overrides: [
          deviceControlManagerProvider.overrideWithValue(manager),
          deviceTargetProvider(target.logicalDeviceId).overrideWithValue(
            const DeviceTargetUnavailable(
              DeviceTargetUnavailableReason.outputStopping,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final result =
          await container
              .read(deviceControlActionsProvider)
              .requestOutput(
                logicalDeviceId: target.logicalDeviceId,
                connectionSessionId: target.connectionSessionId,
                owner: DeviceOutputOwner.preset,
                requestId: 'stopping-session',
              )
              .result;
      expect(result, isA<DeviceOutputGranted>());
    },
  );

  test('device.output-session-state.projects-exact-manager-state', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopSucceeded(),
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final container = ProviderContainer(
      overrides: [deviceControlManagerProvider.overrideWithValue(manager)],
    );
    addTearDown(container.dispose);
    final observed = <DeviceOutputControlState>[];
    final subscription = container.listen<DeviceOutputControlState>(
      deviceOutputSessionStateProvider((
        logicalDeviceId: target.logicalDeviceId,
        connectionSessionId: target.connectionSessionId,
      )),
      (_, next) => observed.add(next),
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    final granted = await _requestOutput(
      manager,
      target: target,
      owner: DeviceOutputOwner.preset,
    );
    await _flush();
    await _flush();
    expect(
      observed.last.isActive((granted as DeviceOutputGranted).grant),
      isTrue,
    );
  });

  test(
    'device.output.preset-last-strength-off.releases-through-safety-stop',
    () async {
      final stopReasons = <DeviceOutputStopReason>[];
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            stopReasons.add(reason);
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      final result = await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.preset,
      );
      final grant = (result as DeviceOutputGranted).grant;
      expect(manager.stateOf(target).isActive(grant), isTrue);
      expect(
        (await grant.output.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 60}),
        )).status,
        DeviceOutputSubmissionStatus.accepted,
      );

      await manager.releaseOutput(grant);
      expect(stopReasons, <DeviceOutputStopReason>[
        DeviceOutputStopReason.released,
      ]);
      expect(manager.stateOf(target).status, DeviceOutputControlStatus.idle);
      expect(
        (await grant.output.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 60}),
        )).status,
        DeviceOutputSubmissionStatus.grantRevoked,
      );
    },
  );

  test('device.request.deduplicates-one-exact-session-and-owner', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopSucceeded(),
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

    final first = manager.requestOutput(
      target: target,
      owner: DeviceOutputOwner.preset,
      requestId: 'same-intent',
    );
    final repeated = manager.requestOutput(
      target: target,
      owner: DeviceOutputOwner.preset,
      requestId: 'same-intent',
    );

    expect(identical(first, repeated), isTrue);
    expect(await first.result, isA<DeviceOutputGranted>());
  });

  test(
    'device.request.story-wins-over-interactive-requests-in-one-batch',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      final preset = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
        requestId: 'preset',
      );
      final story = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.story,
        requestId: 'story',
      );

      expect(
        await story.result,
        isA<DeviceOutputGranted>().having(
          (value) => value.grant.owner,
          'owner',
          DeviceOutputOwner.story,
        ),
      );
      expect(
        await preset.result,
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.policyRejected,
        ),
      );
      expect(manager.stateOf(target).activeOwner, DeviceOutputOwner.story);
    },
  );

  test('device.request.latest-interactive-request-wins-in-one-batch', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopSucceeded(),
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

    final preset = manager.requestOutput(
      target: target,
      owner: DeviceOutputOwner.preset,
      requestId: 'preset',
    );
    final resonance = manager.requestOutput(
      target: target,
      owner: DeviceOutputOwner.resonance,
      requestId: 'resonance',
    );

    expect(
      await resonance.result,
      isA<DeviceOutputGranted>().having(
        (value) => value.grant.owner,
        'owner',
        DeviceOutputOwner.resonance,
      ),
    );
    expect(
      await preset.result,
      isA<DeviceOutputRejected>().having(
        (value) => value.reason,
        'reason',
        DeviceOutputRejectionReason.policyRejected,
      ),
    );
    expect(manager.stateOf(target).activeOwner, DeviceOutputOwner.resonance);
  });

  test(
    'device.request.cancelled-while-stop-pending-never-gets-grant',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            if (reason == DeviceOutputStopReason.released) {
              stopStarted.complete();
              return stopResult.future;
            }
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final resonance =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.resonance,
                  )
                  as DeviceOutputGranted)
              .grant;

      final release = manager.releaseOutput(resonance);
      await stopStarted.future;
      final request = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
        requestId: 'cancel-before-ready',
      );
      expect(await request.cancel(), DeviceOutputCancelResult.cancelled);
      expect(await request.result, isA<DeviceOutputCancelled>());

      stopResult.complete(const DeviceOutputStopSucceeded());
      await release;
      await _flush();
      expect(manager.stateOf(target).status, DeviceOutputControlStatus.idle);
    },
  );

  test(
    'device.request.handoff.late-story-replaces-interactive-before-grant',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            if (reason == DeviceOutputStopReason.ownerPreempted) {
              stopStarted.complete();
              return stopResult.future;
            }
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.resonance,
      );

      final preset = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
        requestId: 'interactive-waiting-for-stop',
      );
      await stopStarted.future;
      final story = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.story,
        requestId: 'late-story',
      );

      expect(
        await preset.result,
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.policyRejected,
        ),
      );
      stopResult.complete(const DeviceOutputStopSucceeded());
      expect(
        await story.result,
        isA<DeviceOutputGranted>().having(
          (value) => value.grant.owner,
          'owner',
          DeviceOutputOwner.story,
        ),
      );
      expect(manager.stateOf(target).activeOwner, DeviceOutputOwner.story);
    },
  );

  test(
    'device.request.handoff.latest-owner-request-replaces-waiting-request',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            if (reason == DeviceOutputStopReason.ownerPreempted) {
              stopStarted.complete();
              return stopResult.future;
            }
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.resonance,
      );

      final olderPreset = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
        requestId: 'older-preset-intent',
      );
      await stopStarted.future;
      final latestPreset = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
        requestId: 'latest-preset-intent',
      );

      expect(
        await olderPreset.result,
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.policyRejected,
        ),
      );
      stopResult.complete(const DeviceOutputStopSucceeded());
      expect(
        await latestPreset.result,
        isA<DeviceOutputGranted>().having(
          (value) => value.grant.owner,
          'owner',
          DeviceOutputOwner.preset,
        ),
      );
      expect(manager.stateOf(target).activeOwner, DeviceOutputOwner.preset);
    },
  );

  test('device.request.unavailable-target-completes-terminal-result', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopSucceeded(),
      ),
    );
    final target = _target(session: 1);

    final request = manager.requestOutput(
      target: target,
      owner: DeviceOutputOwner.preset,
      requestId: 'missing-target',
    );

    expect(
      await request.result,
      isA<DeviceOutputRejected>().having(
        (value) => value.reason,
        'reason',
        DeviceOutputRejectionReason.outputDomainUnavailable,
      ),
    );
    expect(await request.cancel(), DeviceOutputCancelResult.alreadyCompleted);
  });

  test(
    'device.request.handoff.latest-interactive-replaces-waiting-request',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            if (reason == DeviceOutputStopReason.ownerPreempted) {
              stopStarted.complete();
              return stopResult.future;
            }
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.preset,
      );

      final resonance = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.resonance,
        requestId: 'older-interactive',
      );
      await stopStarted.future;
      final preset = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
        requestId: 'newer-interactive',
      );

      expect(
        await resonance.result,
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.policyRejected,
        ),
      );
      stopResult.complete(const DeviceOutputStopSucceeded());
      expect(
        await preset.result,
        isA<DeviceOutputGranted>().having(
          (value) => value.grant.owner,
          'owner',
          DeviceOutputOwner.preset,
        ),
      );
      expect(manager.stateOf(target).activeOwner, DeviceOutputOwner.preset);
    },
  );

  test(
    'device.request.handoff.stop-failure-completes-with-terminal-result',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop:
              (_, reason) async =>
                  reason == DeviceOutputStopReason.ownerPreempted
                      ? const DeviceOutputStopAdapterFailed()
                      : const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.resonance,
      );

      final request = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
        requestId: 'stop-fails',
      );

      expect(
        await request.result,
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.safetyStopFailed,
        ),
      );
      expect(manager.stateOf(target).status, DeviceOutputControlStatus.revoked);
    },
  );

  test(
    'device.request.handoff.invalidation-completes-with-target-unavailable',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            if (reason == DeviceOutputStopReason.ownerPreempted) {
              stopStarted.complete();
              return stopResult.future;
            }
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.resonance,
      );

      final request = manager.requestOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
        requestId: 'invalidated-while-stopping',
      );
      await stopStarted.future;
      final invalidated = manager.handleTargetLifecycle(
        BleOutputTargetInvalidated(
          _bleTarget(1),
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );

      expect(
        await request.result,
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.targetUnavailable,
        ),
      );
      await invalidated;
      // The adapter completion may arrive after the Registry has already
      // resolved this exact session as unavailable; it cannot revive a grant.
      stopResult.complete(const DeviceOutputStopSucceeded());
      await _flush();
      expect(
        manager.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
    },
  );

  test(
    'device.control-manager.story-owner-excludes-interactive-owner',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.story,
      );

      expect(
        await _requestOutput(
          manager,
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.policyRejected,
        ),
      );
    },
  );

  test('device.control-manager.release-completes-on-stop-failure', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, reason) async {
          expect(reason, DeviceOutputStopReason.released);
          return const DeviceOutputStopAdapterFailed();
        },
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant =
        (await _requestOutput(
                  manager,
                  target: target,
                  owner: DeviceOutputOwner.preset,
                )
                as DeviceOutputGranted)
            .grant;

    await manager.releaseOutput(grant);

    expect(manager.stateOf(target).status, DeviceOutputControlStatus.revoked);
    expect(
      manager.stateOf(target).revocationReason,
      DeviceOutputRevocationReason.safetyStopFailed,
    );
    expect(
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.preset,
      ),
      isA<DeviceOutputRejected>().having(
        (value) => value.reason,
        'reason',
        DeviceOutputRejectionReason.safetyStopFailed,
      ),
    );
  });

  test('device.control-manager.release-completes-target-unavailable', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopTargetUnavailable(),
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant =
        (await _requestOutput(
                  manager,
                  target: target,
                  owner: DeviceOutputOwner.preset,
                )
                as DeviceOutputGranted)
            .grant;

    await manager.releaseOutput(grant);

    expect(
      manager.stateOf(target).status,
      DeviceOutputControlStatus.unavailable,
    );
    expect(
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.preset,
      ),
      isA<DeviceOutputRejected>().having(
        (value) => value.reason,
        'reason',
        DeviceOutputRejectionReason.outputDomainUnavailable,
      ),
    );
  });

  test('device.control-manager.handoff-projects-target-unavailable', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop:
            (_, reason) async =>
                reason == DeviceOutputStopReason.ownerPreempted
                    ? const DeviceOutputStopTargetUnavailable()
                    : const DeviceOutputStopSucceeded(),
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    await _requestOutput(
      manager,
      target: target,
      owner: DeviceOutputOwner.preset,
    );

    expect(
      await _requestOutput(
        manager,
        target: target,
        owner: DeviceOutputOwner.resonance,
      ),
      isA<DeviceOutputRejected>().having(
        (value) => value.reason,
        'reason',
        DeviceOutputRejectionReason.targetUnavailable,
      ),
    );
    expect(
      manager.stateOf(target).status,
      DeviceOutputControlStatus.unavailable,
    );
  });

  test(
    'device.control-manager.idle-stop-ticket-keeps-grant-and-shares-release',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final reasons = <DeviceOutputStopReason>[];
      var stopCalls = 0;
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            stopCalls += 1;
            reasons.add(reason);
            stopStarted.complete();
            return stopResult.future;
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;

      final idle = grant.output.submitIdle();
      await stopStarted.future;
      final release = manager.releaseOutput(grant);
      await _flush();
      expect(stopCalls, 1);
      expect(reasons, <DeviceOutputStopReason>[
        DeviceOutputStopReason.idleRequested,
      ]);

      stopResult.complete(const DeviceOutputStopSucceeded());
      expect((await idle).status, DeviceOutputSubmissionStatus.accepted);
      await release;
      expect(manager.stateOf(target).status, DeviceOutputControlStatus.idle);
    },
  );

  test('device.control-manager.rejects-explicit-unsupported-channel', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopSucceeded(),
        supportedChannels: const <WaveformChannel>{WaveformChannel.vibration},
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant =
        (await _requestOutput(
                  manager,
                  target: target,
                  owner: DeviceOutputOwner.preset,
                )
                as DeviceOutputGranted)
            .grant;

    expect(
      (await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.swing: 30},
        ),
      )).status,
      DeviceOutputSubmissionStatus.unsupportedChannel,
    );
  });

  test(
    'device.control-manager.accepts-zero-placeholder-for-unsupported-channel',
    () async {
      final submitted = <DeviceSignalFrame>[];
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
          supportedChannels: const <WaveformChannel>{WaveformChannel.vibration},
          onSubmit: (_, frame) async {
            submitted.add(frame);
            return const DeviceOutputAdapterSubmitted();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;

      expect(
        (await grant.output.submit(
          DeviceSignalFrame(
            levels: const <WaveformChannel, int>{
              WaveformChannel.swing: 0,
              WaveformChannel.vibration: 66,
            },
          ),
        )).status,
        DeviceOutputSubmissionStatus.accepted,
      );
      expect(submitted, hasLength(1));
      expect(submitted.single.levelOf(WaveformChannel.vibration), 66);
    },
  );

  test(
    'device.control-manager.owns-delay-and-duration-with-injected-clock',
    () async {
      final clock = _FakeClock();
      var idleCalls = 0;
      final submitted = <DeviceSignalFrame>[];
      final manager = _createManager(
        clock: clock,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
          onSubmit: (_, frame) async {
            submitted.add(frame);
            return const DeviceOutputAdapterSubmitted();
          },
          onIdle: (_) async {
            idleCalls += 1;
            return const DeviceOutputAdapterSubmitted();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.story,
                  )
                  as DeviceOutputGranted)
              .grant;

      expect(
        (await grant.output.submit(
          DeviceSignalFrame(
            levels: const <WaveformChannel, int>{WaveformChannel.vibration: 80},
            delayMs: 20,
            durationMs: 30,
          ),
        )).status,
        DeviceOutputSubmissionStatus.accepted,
      );
      expect(submitted, isEmpty);

      clock.elapse(const Duration(milliseconds: 20));
      await _flush();
      expect(submitted, hasLength(1));
      expect(submitted.single.delayMs, 0);
      expect(submitted.single.durationMs, 30);

      clock.elapse(const Duration(milliseconds: 30));
      await _flush();
      expect(idleCalls, 1);
      expect(manager.stateOf(target).isActive(grant), isTrue);
      expect(
        (await grant.output.submit(
          DeviceSignalFrame(
            levels: const <WaveformChannel, int>{WaveformChannel.vibration: 20},
          ),
        )).status,
        DeviceOutputSubmissionStatus.accepted,
      );
    },
  );

  test(
    'device.control-manager.replacing-running-frame-stops-before-delayed-frame',
    () async {
      final clock = _FakeClock();
      var idleCalls = 0;
      final submitted = <DeviceSignalFrame>[];
      final manager = _createManager(
        clock: clock,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
          onSubmit: (_, frame) async {
            submitted.add(frame);
            return const DeviceOutputAdapterSubmitted();
          },
          onIdle: (_) async {
            idleCalls += 1;
            return const DeviceOutputAdapterSubmitted();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;

      await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.vibration: 40},
        ),
      );
      await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.vibration: 90},
          delayMs: 20,
        ),
      );
      await _flush();
      expect(idleCalls, 1);
      expect(submitted.single.levelOf(WaveformChannel.vibration), 40);

      clock.elapse(const Duration(milliseconds: 20));
      await _flush();
      expect(submitted, hasLength(2));
      expect(submitted.last.levelOf(WaveformChannel.vibration), 90);
    },
  );

  test(
    'device.control-manager.immediate-frame-refresh-does-not-safety-stop',
    () async {
      var idleCalls = 0;
      final submitted = <DeviceSignalFrame>[];
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
          onSubmit: (_, frame) async {
            submitted.add(frame);
            return const DeviceOutputAdapterSubmitted();
          },
          onIdle: (_) async {
            idleCalls += 1;
            return const DeviceOutputAdapterSubmitted();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;

      await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.vibration: 40},
        ),
      );
      await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.vibration: 90},
        ),
      );
      await _flush();

      expect(idleCalls, 0);
      expect(submitted, hasLength(2));
      expect(submitted.last.levelOf(WaveformChannel.vibration), 90);
    },
  );

  test(
    'device.control-manager.superseded-started-write-failure-revokes-current-grant',
    () async {
      final dispatches = <DeviceOutputDispatch>[];
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
          onDispatch: (_, dispatch) => dispatches.add(dispatch),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final states = <DeviceOutputControlState>[];
      final subscription = manager.watch(target).listen(states.add);
      addTearDown(subscription.cancel);
      await _flush();
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;

      await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.swing: 30},
        ),
      );
      await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.vibration: 80},
        ),
      );
      expect(dispatches, hasLength(2));

      dispatches.first.onOutputWriteFailed();
      await _flush();

      expect(
        states,
        contains(
          isA<DeviceOutputControlState>()
              .having(
                (state) => state.status,
                'status',
                DeviceOutputControlStatus.revoked,
              )
              .having(
                (state) => state.revocationReason,
                'reason',
                DeviceOutputRevocationReason.outputWriteFailed,
              ),
        ),
      );
      expect(
        (await grant.output.submit(
          DeviceSignalFrame(
            levels: const <WaveformChannel, int>{WaveformChannel.swing: 40},
          ),
        )).status,
        DeviceOutputSubmissionStatus.grantRevoked,
      );
      expect(manager.stateOf(target).status, DeviceOutputControlStatus.idle);
    },
  );

  test('device.control-manager.terminate.closes-gate-before-stop', () async {
    final stopStarted = Completer<void>();
    final stopResult = Completer<DeviceOutputStopResult>();
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, reason) async {
          expect(reason, DeviceOutputStopReason.disconnectRequested);
          stopStarted.complete();
          return stopResult.future;
        },
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

    final termination = manager.terminateTarget(target);
    await stopStarted.future;

    expect(manager.stateOf(target).status, DeviceOutputControlStatus.revoked);
    final joinedTermination = manager.terminateTarget(target);
    stopResult.complete(const DeviceOutputStopSucceeded());
    expect(await termination, isA<DeviceOutputStopped>());
    expect(await joinedTermination, isA<DeviceOutputStopped>());
  });

  test(
    'device.control-manager.terminate-all-sessions.stops-every-active-exact-session',
    () async {
      final stopped = <DeviceSignalControlTarget>[];
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (target, reason) async {
            expect(reason, DeviceOutputStopReason.disconnectRequested);
            stopped.add(target);
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      const first = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 3,
      );
      const second = BleDeviceOutputTarget(
        logicalDeviceId: 'device-b',
        connectionSessionId: 7,
      );
      await manager.handleTargetLifecycle(const BleOutputTargetReady(first));
      await manager.handleTargetLifecycle(const BleOutputTargetReady(second));

      await manager.terminateAllSessions();

      expect(
        stopped.map((target) => target.key),
        containsAll(<String>[
          const DeviceSignalControlTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 3,
          ).key,
          const DeviceSignalControlTarget(
            logicalDeviceId: 'device-b',
            connectionSessionId: 7,
          ).key,
        ]),
      );
      expect(
        manager
            .stateOf(
              const DeviceSignalControlTarget(
                logicalDeviceId: 'device-a',
                connectionSessionId: 3,
              ),
            )
            .status,
        DeviceOutputControlStatus.revoked,
      );
      expect(
        manager
            .stateOf(
              const DeviceSignalControlTarget(
                logicalDeviceId: 'device-b',
                connectionSessionId: 7,
              ),
            )
            .status,
        DeviceOutputControlStatus.revoked,
      );
    },
  );

  test(
    'device.control-manager.dispose-registers-session-stop-before-dropping-slot',
    () async {
      final registry = BleOutputStopRegistry();
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = DeviceControlManager(
        outputStopRegistry: registry,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            expect(reason, DeviceOutputStopReason.sessionInvalidated);
            stopStarted.complete();
            return stopResult.future;
          },
        ),
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      await manager.dispose();
      await stopStarted.future;

      expect(
        registry.statusOf(_bleTarget(1)),
        BleOutputStopSessionStatus.pending,
      );
      stopResult.complete(const DeviceOutputStopSucceeded());
      await _flush();
      expect(
        registry.statusOf(_bleTarget(1)),
        BleOutputStopSessionStatus.ready,
      );
    },
  );

  test('device.control-manager.stop-ticket-survives-manager-rebuild', () async {
    final registry = BleOutputStopRegistry();
    final stopStarted = Completer<void>();
    final stopResult = Completer<DeviceOutputStopResult>();
    var stopCalls = 0;
    final first = _createManager(
      outputStopRegistry: registry,
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async {
          stopCalls += 1;
          stopStarted.complete();
          return stopResult.future;
        },
      ),
    );
    final target = _target(session: 1);
    await first.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final firstTermination = first.terminateTarget(target);
    await stopStarted.future;
    await first.dispose();

    final rebuilt = _createManager(
      outputStopRegistry: registry,
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async {
          stopCalls += 1;
          return const DeviceOutputStopSucceeded();
        },
      ),
    );
    await rebuilt.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final rebuiltTermination = rebuilt.terminateTarget(target);
    await _flush();
    expect(stopCalls, 1);

    stopResult.complete(const DeviceOutputStopSucceeded());
    expect(await firstTermination, isA<DeviceOutputStopped>());
    expect(await rebuiltTermination, isA<DeviceOutputStopped>());
  });

  test(
    'device.control-manager.rebuilt-pending-stop-rejects-grant-and-preserves-failure-lock',
    () async {
      final registry = BleOutputStopRegistry();
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final first = _createManager(
        outputStopRegistry: registry,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async {
            stopStarted.complete();
            return stopResult.future;
          },
        ),
      );
      final target = _target(session: 1);
      await first.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      unawaited(first.terminateTarget(target));
      await stopStarted.future;
      await first.dispose();

      final rebuilt = _createManager(
        outputStopRegistry: registry,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      await rebuilt.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      expect(
        await _requestOutput(
          rebuilt,
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputRejected>().having(
          (result) => result.reason,
          'reason',
          DeviceOutputRejectionReason.safetyStopFailed,
        ),
      );

      stopResult.complete(const DeviceOutputStopAdapterFailed());
      await _flush();
      expect(
        rebuilt.stateOf(target).revocationReason,
        DeviceOutputRevocationReason.safetyStopFailed,
      );
    },
  );

  test(
    'device.control-manager.terminate.ignores-unknown-or-old-session',
    () async {
      var stopCalls = 0;
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async {
            stopCalls += 1;
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(2)));

      expect(
        await manager.terminateTarget(_target(session: 1)),
        isA<DeviceOutputAlreadyInactive>(),
      );
      expect(stopCalls, 0);
      expect(
        manager.stateOf(_target(session: 2)).status,
        DeviceOutputControlStatus.idle,
      );
    },
  );

  test(
    'device.control-manager.terminate.keeps-revoked-after-stop-failure',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopAdapterFailed(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      expect(
        await manager.terminateTarget(target),
        isA<DeviceOutputSafetyStopFailed>(),
      );
      final state = manager.stateOf(target);
      expect(state.status, DeviceOutputControlStatus.revoked);
      expect(
        state.revocationReason,
        DeviceOutputRevocationReason.safetyStopFailed,
      );
    },
  );

  test('device.target.output-loss.revokes-grant', () async {
    final stopped = <DeviceSignalControlTarget>[];
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (target, reason) async {
          expect(reason, DeviceOutputStopReason.sessionInvalidated);
          stopped.add(target);
          return const DeviceOutputStopSucceeded();
        },
      ),
    );
    final oldTarget = _target(session: 1);
    final replacement = _target(session: 2);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(2)));
    final oldGrant =
        (await _requestOutput(
                  manager,
                  target: oldTarget,
                  owner: DeviceOutputOwner.resonance,
                )
                as DeviceOutputGranted)
            .grant;

    await manager.handleTargetLifecycle(
      BleOutputTargetInvalidated(
        _bleTarget(1),
        BleOutputTargetInvalidationReason.replaced,
      ),
    );

    expect(stopped, hasLength(1));
    expect(stopped.single.logicalDeviceId, oldTarget.logicalDeviceId);
    expect(stopped.single.connectionSessionId, oldTarget.connectionSessionId);
    expect(
      manager.stateOf(oldTarget).status,
      DeviceOutputControlStatus.unavailable,
    );
    expect(manager.stateOf(replacement).status, DeviceOutputControlStatus.idle);
    expect(
      (await oldGrant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.vibration: 40},
        ),
      )).status,
      DeviceOutputSubmissionStatus.grantRevoked,
    );
    expect(
      await _requestOutput(
        manager,
        target: replacement,
        owner: DeviceOutputOwner.resonance,
      ),
      isA<DeviceOutputGranted>(),
    );
  });

  test(
    'device.control-manager.rebuilt-invalidated-session-remains-unavailable',
    () async {
      final registry = BleOutputStopRegistry();
      final first = _createManager(
        outputStopRegistry: registry,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await first.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await first.handleTargetLifecycle(
        BleOutputTargetInvalidated(
          _bleTarget(1),
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await first.dispose();

      final rebuilt = _createManager(
        outputStopRegistry: registry,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      await rebuilt.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      expect(
        rebuilt.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
      expect(
        await _requestOutput(
          rebuilt,
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputRejected>().having(
          (result) => result.reason,
          'reason',
          DeviceOutputRejectionReason.targetUnavailable,
        ),
      );
    },
  );

  test(
    'device.control-manager.invalidated-session-rejects-acquire-as-target-unavailable',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await manager.handleTargetLifecycle(
        BleOutputTargetInvalidated(
          _bleTarget(1),
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );

      expect(
        await _requestOutput(
          manager,
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.targetUnavailable,
        ),
      );
    },
  );

  test(
    'device.control-manager.state.reports-unavailable-for-inactive-session',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);

      expect(
        manager.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
      expect(
        (await manager.watch(target).first).status,
        DeviceOutputControlStatus.unavailable,
      );

      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await manager.handleTargetLifecycle(
        BleOutputTargetInvalidated(
          _bleTarget(1),
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );

      expect(
        manager.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
      expect(
        (await manager.watch(target).first).status,
        DeviceOutputControlStatus.unavailable,
      );
    },
  );

  test(
    'device.control-manager.watch.linearizes-first-snapshot-before-change',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      final states = manager.watch(target).take(2).toList();
      manager.setProductConflictFence(
        keys: <DeviceExactSessionKey>[
          const DeviceExactSessionKey(
            logicalDeviceId: 'device',
            connectionSessionId: 1,
          ),
        ],
        active: true,
      );

      expect(
        (await states).map((state) => state.status),
        <DeviceOutputControlStatus>[
          DeviceOutputControlStatus.idle,
          DeviceOutputControlStatus.revoked,
        ],
      );
    },
  );

  test(
    'device.control-manager.watch.allows-provider-relisten-after-disconnect',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      final states = manager.watch(target);
      final first = <DeviceOutputControlState>[];
      final second = <DeviceOutputControlState>[];
      final firstSubscription = states.listen(first.add);
      final secondSubscription = states.listen(second.add);
      await _flush();

      expect(first.single.status, DeviceOutputControlStatus.idle);
      expect(second, isEmpty);
      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[
          DeviceExactSessionKey(
            logicalDeviceId: 'device',
            connectionSessionId: 1,
          ),
        ],
        active: true,
      );
      await _flush();
      expect(first.last.status, DeviceOutputControlStatus.revoked);
      expect(second.single.status, DeviceOutputControlStatus.revoked);

      await firstSubscription.cancel();
      await secondSubscription.cancel();

      expect((await states.first).status, DeviceOutputControlStatus.revoked);
    },
  );

  test(
    'device.control-manager.watch.provider-rebuilds-after-external-disconnect',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final activeTarget = StateProvider<DeviceSignalControlTarget?>(
        (_) => target,
      );
      var builds = 0;
      final observed = StreamProvider.autoDispose<DeviceOutputControlState>((
        ref,
      ) {
        builds++;
        final currentTarget = ref.watch(activeTarget);
        return currentTarget == null
            ? const Stream<DeviceOutputControlState>.empty()
            : manager.watch(currentTarget);
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final snapshots = <AsyncValue<DeviceOutputControlState>>[];
      final listener = container.listen<AsyncValue<DeviceOutputControlState>>(
        observed,
        (_, next) => snapshots.add(next),
        fireImmediately: true,
      );
      addTearDown(listener.close);
      await _flush();

      // This is the path taken when the last controller strength is closed:
      // release performs a safety stop and publishes transitioning/idle while
      // a StreamProvider is rebuilding from the same Manager observation.
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;
      await _flush();
      await manager.releaseOutput(grant);
      await _flush();
      await _flush();

      container.read(activeTarget.notifier).state = null;
      await _flush();
      await _flush();
      container.read(activeTarget.notifier).state = target;
      await _flush();
      await _flush();
      container.invalidate(observed);
      await _flush();
      await _flush();

      expect(builds, greaterThanOrEqualTo(3));
      expect(snapshots.where((value) => value.hasError), isEmpty);
      expect(
        snapshots
            .map((value) => value.valueOrNull?.status)
            .whereType<DeviceOutputControlStatus>(),
        containsAll(<DeviceOutputControlStatus>[
          DeviceOutputControlStatus.transitioning,
          DeviceOutputControlStatus.idle,
        ]),
      );
    },
  );

  test(
    'device.control-manager.watch.delivers-atomic-initial-snapshot-and-revisions',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      final states = manager.watch(target).take(4).toList();
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;
      await manager.terminateTarget(target);
      await manager.handleTargetLifecycle(
        BleOutputTargetInvalidated(
          _bleTarget(1),
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );

      final emitted = await states;
      expect(emitted.map((state) => state.status), <DeviceOutputControlStatus>[
        DeviceOutputControlStatus.idle,
        DeviceOutputControlStatus.granted,
        DeviceOutputControlStatus.revoked,
        DeviceOutputControlStatus.unavailable,
      ]);
      for (var index = 1; index < emitted.length; index++) {
        expect(
          emitted[index].revision,
          greaterThan(emitted[index - 1].revision),
        );
      }
      expect(emitted[1].isActive(grant), isTrue);
    },
  );

  test(
    'device.control-manager.watch.deduplicates-unchanged-control-state',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      final emitted = <DeviceOutputControlState>[];
      final subscription = manager.watch(target).listen(emitted.add);
      const key = DeviceExactSessionKey(
        logicalDeviceId: 'device',
        connectionSessionId: 1,
      );
      manager.setProductConflictFence(
        keys: <DeviceExactSessionKey>[key],
        active: true,
      );
      manager.setProductConflictFence(
        keys: <DeviceExactSessionKey>[key],
        active: true,
      );
      await _flush();
      await subscription.cancel();

      expect(emitted.map((state) => state.status), <DeviceOutputControlStatus>[
        DeviceOutputControlStatus.idle,
        DeviceOutputControlStatus.revoked,
      ]);
    },
  );

  test(
    'device.control-manager.domain-watch.linearizes-first-snapshot-and-deduplicates',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      final domains =
          manager
              .watchOutputDomain(
                logicalDeviceId: 'device',
                connectionSessionId: 1,
              )
              .take(2)
              .toList();
      manager.setProductConflictFence(
        keys: <DeviceExactSessionKey>[
          const DeviceExactSessionKey(
            logicalDeviceId: 'device',
            connectionSessionId: 1,
          ),
        ],
        active: true,
      );

      expect((await domains).map((domain) => domain.runtimeType), <Type>[
        DeviceOutputDomainReady,
        DeviceOutputDomainUnavailable,
      ]);
      expect(
        (await manager
                .watchOutputDomain(
                  logicalDeviceId: 'device',
                  connectionSessionId: 1,
                )
                .first)
            is DeviceOutputDomainUnavailable,
        isTrue,
      );
    },
  );

  test(
    'device.control-manager.domain-watch.allows-provider-relisten-after-disconnect',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      final domains = manager.watchOutputDomain(
        logicalDeviceId: 'device',
        connectionSessionId: 1,
      );
      final first = <DeviceOutputDomainAvailability>[];
      final second = <DeviceOutputDomainAvailability>[];
      final firstSubscription = domains.listen(first.add);
      final secondSubscription = domains.listen(second.add);
      await _flush();

      expect(first.single, isA<DeviceOutputDomainReady>());
      expect(second, isEmpty);
      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[
          DeviceExactSessionKey(
            logicalDeviceId: 'device',
            connectionSessionId: 1,
          ),
        ],
        active: true,
      );
      await _flush();
      expect(first.last, isA<DeviceOutputDomainUnavailable>());
      expect(second.single, isA<DeviceOutputDomainUnavailable>());

      await firstSubscription.cancel();
      await secondSubscription.cancel();

      expect(await domains.first, isA<DeviceOutputDomainUnavailable>());
    },
  );

  test(
    'device.control-manager.ready-without-adapter-keeps-target-unavailable',
    () async {
      final manager = _createManager(adapterFactory: const _NoAdapterFactory());
      final target = _target(session: 1);

      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      expect(
        manager.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
      expect(
        await manager.terminateTarget(target),
        isA<DeviceOutputAlreadyInactive>(),
      );
    },
  );

  test(
    'device.control-manager.invalidated-session-never-reopens-on-late-ready',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);

      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await manager.handleTargetLifecycle(
        BleOutputTargetInvalidated(
          _bleTarget(1),
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      expect(
        manager.outputDomainOf(
          logicalDeviceId: 'device',
          connectionSessionId: 1,
        ),
        isA<DeviceOutputDomainUnavailable>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputDomainUnavailableReason.outputInvalidated,
        ),
      );
      expect(
        manager.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
    },
  );

  test(
    'device.control-manager.product-conflict-revokes-and-only-reopens-after-clear',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final grant =
          (await _requestOutput(
                    manager,
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;

      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[
          DeviceExactSessionKey(
            logicalDeviceId: 'device',
            connectionSessionId: 1,
          ),
        ],
        active: true,
      );
      await _flush();

      expect(
        manager.stateOf(target).revocationReason,
        DeviceOutputRevocationReason.productConflict,
      );
      expect(
        (await grant.output.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 50}),
        )).status,
        DeviceOutputSubmissionStatus.grantRevoked,
      );

      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[
          DeviceExactSessionKey(
            logicalDeviceId: 'device',
            connectionSessionId: 1,
          ),
        ],
        active: false,
      );

      expect(manager.stateOf(target).status, DeviceOutputControlStatus.idle);
      expect(
        await _requestOutput(
          manager,
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputGranted>(),
      );
    },
  );

  test(
    'device.control-manager.product-conflict-clear-waits-for-pending-stop-once',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, reason) async {
            expect(reason, DeviceOutputStopReason.productConflict);
            stopStarted.complete();
            return stopResult.future;
          },
        ),
      );
      final target = _target(session: 1);
      const key = DeviceExactSessionKey(
        logicalDeviceId: 'device',
        connectionSessionId: 1,
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[key],
        active: true,
      );
      await stopStarted.future;
      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[key],
        active: false,
      );

      expect(
        manager.stateOf(target).revocationReason,
        DeviceOutputRevocationReason.productConflict,
      );

      stopResult.complete(const DeviceOutputStopSucceeded());
      await _flush();

      expect(manager.stateOf(target).status, DeviceOutputControlStatus.idle);
      expect(
        await _requestOutput(
          manager,
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputGranted>(),
      );
    },
  );

  test(
    'device.control-manager.product-conflict-reentry-keeps-pending-fence',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async {
            stopStarted.complete();
            return stopResult.future;
          },
        ),
      );
      final target = _target(session: 1);
      const key = DeviceExactSessionKey(
        logicalDeviceId: 'device',
        connectionSessionId: 1,
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[key],
        active: true,
      );
      await stopStarted.future;
      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[key],
        active: false,
      );
      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[key],
        active: true,
      );
      stopResult.complete(const DeviceOutputStopSucceeded());
      await _flush();

      expect(
        manager.stateOf(target).revocationReason,
        DeviceOutputRevocationReason.productConflict,
      );
      expect(
        await _requestOutput(
          manager,
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputRejected>().having(
          (result) => result.reason,
          'reason',
          DeviceOutputRejectionReason.targetUnavailable,
        ),
      );
    },
  );

  test(
    'device.control-manager.product-conflict-failed-stop-never-auto-unlocks',
    () async {
      final stopStarted = Completer<void>();
      final stopResult = Completer<DeviceOutputStopResult>();
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async {
            stopStarted.complete();
            return stopResult.future;
          },
        ),
      );
      final target = _target(session: 1);
      const key = DeviceExactSessionKey(
        logicalDeviceId: 'device',
        connectionSessionId: 1,
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[key],
        active: true,
      );
      await stopStarted.future;
      manager.setProductConflictFence(
        keys: const <DeviceExactSessionKey>[key],
        active: false,
      );
      stopResult.complete(const DeviceOutputStopAdapterFailed());
      await _flush();

      final state = manager.stateOf(target);
      expect(state.status, DeviceOutputControlStatus.revoked);
      expect(
        state.revocationReason,
        DeviceOutputRevocationReason.safetyStopFailed,
      );
      expect(
        await _requestOutput(
          manager,
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputRejected>().having(
          (result) => result.reason,
          'reason',
          DeviceOutputRejectionReason.safetyStopFailed,
        ),
      );
    },
  );
}

DeviceSignalControlTarget _target({required int session}) =>
    DeviceSignalControlTarget(
      logicalDeviceId: 'device',
      connectionSessionId: session,
    );

final class _DormantTimer implements Timer {
  bool _active = true;
  @override
  bool get isActive => _active;
  @override
  int get tick => 0;
  @override
  void cancel() { _active = false; }
}

final class _ManagerBridgeActions implements DeviceControlActions {
  _ManagerBridgeActions(this.manager);
  final DeviceControlManager manager;
  int releaseCalls = 0;

  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId,
      required int connectionSessionId, required DeviceOutputOwner owner, required String requestId}) =>
      manager.requestOutput(target: DeviceSignalControlTarget(
        logicalDeviceId: logicalDeviceId, connectionSessionId: connectionSessionId,
      ), owner: owner, requestId: requestId);

  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) {
    releaseCalls++;
    return manager.releaseOutput(grant);
  }

  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) => manager.watch(DeviceSignalControlTarget(
        logicalDeviceId: logicalDeviceId, connectionSessionId: connectionSessionId,
      ));
}

BleDeviceOutputTarget _bleTarget(int session) => BleDeviceOutputTarget(
  logicalDeviceId: 'device',
  connectionSessionId: session,
);

DeviceControlManager _createManager({
  required DeviceLogicalOutputAdapterFactory adapterFactory,
  DeviceOutputClock? clock,
  BleOutputStopRegistry? outputStopRegistry,
}) {
  final manager = DeviceControlManager(
    adapterFactory: adapterFactory,
    clock: clock,
    outputStopRegistry: outputStopRegistry,
  );
  addTearDown(manager.dispose);
  return manager;
}

class _RecordingAdapterFactory implements DeviceLogicalOutputAdapterFactory {
  _RecordingAdapterFactory({
    required this.stop,
    this.supportedChannels = const <WaveformChannel>{
      WaveformChannel.swing,
      WaveformChannel.vibration,
    },
    this.onSubmit,
    this.onDispatch,
    this.onIdle,
  });

  final Future<DeviceOutputStopResult> Function(
    DeviceSignalControlTarget target,
    DeviceOutputStopReason reason,
  )
  stop;
  final Set<WaveformChannel> supportedChannels;
  final Future<DeviceOutputAdapterSubmissionResult> Function(
    DeviceSignalControlTarget target,
    DeviceSignalFrame frame,
  )?
  onSubmit;
  final void Function(
    DeviceSignalControlTarget target,
    DeviceOutputDispatch dispatch,
  )?
  onDispatch;
  final Future<DeviceOutputAdapterSubmissionResult> Function(
    DeviceSignalControlTarget target,
  )?
  onIdle;

  @override
  DeviceLogicalOutputAdapter? create(BleDeviceOutputTarget target) =>
      _RecordingAdapter(
        DeviceSignalControlTarget(
          logicalDeviceId: target.logicalDeviceId,
          connectionSessionId: target.connectionSessionId,
        ),
        stop,
        supportedChannels,
        onSubmit,
        onDispatch,
        onIdle,
      );
}

class _RecordingAdapter implements DeviceLogicalOutputAdapter {
  _RecordingAdapter(
    this._target,
    this._stop,
    this.supportedChannels,
    this._onSubmit,
    this._onDispatch,
    this._onIdle,
  );

  final DeviceSignalControlTarget _target;
  final Future<DeviceOutputStopResult> Function(
    DeviceSignalControlTarget target,
    DeviceOutputStopReason reason,
  )
  _stop;
  @override
  final Set<WaveformChannel> supportedChannels;
  final Future<DeviceOutputAdapterSubmissionResult> Function(
    DeviceSignalControlTarget target,
    DeviceSignalFrame frame,
  )?
  _onSubmit;
  final void Function(
    DeviceSignalControlTarget target,
    DeviceOutputDispatch dispatch,
  )?
  _onDispatch;
  final Future<DeviceOutputAdapterSubmissionResult> Function(
    DeviceSignalControlTarget target,
  )?
  _onIdle;

  @override
  Future<DeviceOutputAdapterSubmissionResult> submit({
    required DeviceOutputDispatch dispatch,
    required DeviceOutputOwner owner,
  }) async {
    _onDispatch?.call(_target, dispatch);
    return _onSubmit?.call(_target, dispatch.frame) ??
        const DeviceOutputAdapterSubmitted();
  }

  @override
  Future<DeviceOutputAdapterSubmissionResult> submitIdle() async =>
      _onIdle?.call(_target) ?? const DeviceOutputAdapterSubmitted();

  @override
  void stop(DeviceOutputStopRequest request) {
    unawaited(
      _completeStop(request).then(
        (result) => request.reportCompletion(switch (result) {
          DeviceOutputStopSucceeded() => BleOutputStopExecutionResult.stopped,
          DeviceOutputStopTargetUnavailable() =>
            BleOutputStopExecutionResult.targetUnavailable,
          DeviceOutputStopAdapterFailed() =>
            BleOutputStopExecutionResult.failed,
        }),
        onError:
            (_, _) =>
                request.reportCompletion(BleOutputStopExecutionResult.failed),
      ),
    );
  }

  Future<DeviceOutputStopResult> _completeStop(
    DeviceOutputStopRequest request,
  ) async {
    final idleResult = await _onIdle?.call(_target);
    if (idleResult != null && idleResult is! DeviceOutputAdapterSubmitted) {
      return const DeviceOutputStopAdapterFailed();
    }
    return _stop(_target, request.reason);
  }
}

class _NoAdapterFactory implements DeviceLogicalOutputAdapterFactory {
  const _NoAdapterFactory();

  @override
  DeviceLogicalOutputAdapter? create(BleDeviceOutputTarget target) => null;
}

class _FakeClock implements DeviceOutputClock {
  final List<_FakeTimer> _timers = <_FakeTimer>[];
  var _elapsed = Duration.zero;

  @override
  Duration get now => _elapsed;

  @override
  Timer schedule(Duration delay, void Function() callback) {
    final timer = _FakeTimer(_elapsed + delay, callback);
    _timers.add(timer);
    return timer;
  }

  void elapse(Duration duration) {
    _elapsed += duration;
    for (final timer in List<_FakeTimer>.from(_timers)) {
      if (timer.due <= _elapsed && timer.isActive) timer.fire();
    }
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this.due, this._callback);

  final Duration due;
  final void Function() _callback;
  var _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() => _active = false;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

var _testRequestSequence = 0;

/// The Manager's test-only immediate request helper still exercises the
/// public cancellable request contract; production has no acquire shortcut.
Future<DeviceOutputGrantResult> _requestOutput(
  DeviceControlManager manager, {
  required DeviceSignalControlTarget target,
  required DeviceOutputOwner owner,
}) =>
    manager
        .requestOutput(
          target: target,
          owner: owner,
          requestId: 'manager-test-${_testRequestSequence++}',
        )
        .result;
