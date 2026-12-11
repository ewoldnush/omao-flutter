import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/device_cleanup_tracker.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_device_observation.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';

final class _Request implements DeviceOutputRequest {
  final cancelResult = Completer<DeviceOutputCancelResult>();
  final requestResult = Completer<DeviceOutputGrantResult>();
  int cancelCalls = 0;
  @override
  Future<DeviceOutputGrantResult> get result => requestResult.future;
  @override
  Future<DeviceOutputCancelResult> cancel() { cancelCalls++; return cancelResult.future; }
}

final class _Actions implements DeviceControlActions {
  final releaseResult = Completer<void>();
  final states = StreamController<DeviceOutputControlState>.broadcast(sync: true);
  int releaseCalls = 0;
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) { releaseCalls++; return releaseResult.future; }
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) => states.stream;
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId, required int connectionSessionId,
      required DeviceOutputOwner owner, required String requestId}) => throw UnimplementedError();
}

final class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

final class _Clock implements UnityDeviceClock {
  @override
  int elapsedMilliseconds = 0;
}

final class _EmptyCatalog implements DeviceConnectionRuntimeCatalog {
  @override
  List<DeviceRuntimeSnapshot> get devices => const [];
  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices => const [];
  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) => null;
  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);

  test('bridge.grant-ledger.app-lifetime.survives-view-rebuild', () {
    final actions = _Actions();
    final data = StateProvider<int>((ref) => 0);
    final view = Provider((ref) {
      ref.watch(data);
      return ref.read(unityDeviceGrantLedgerProvider);
    });
    final container = ProviderContainer(overrides: [
      deviceControlActionsProvider.overrideWithValue(actions),
      deviceConnectionRuntimeCatalogProvider.overrideWithValue(_EmptyCatalog()),
      unityDeviceObservationsProvider.overrideWithValue(const []),
    ]);
    addTearDown(() { container.dispose(); unawaited(actions.states.close()); });
    final original = container.read(view);
    container.read(data.notifier).state++;
    expect(container.read(view), same(original));
    expect(container.read(unityDeviceGrantLedgerProvider), same(original));
  });

  test('bridge.cleanup.provider.survives-data-rebuild', () {
    final actions = _Actions();
    final data = StateProvider<int>((ref) => 0);
    final view = Provider<DeviceCleanupTracker>((ref) {
      ref.watch(data);
      return ref.read(unityDeviceCleanupTrackerProvider);
    });
    final container = ProviderContainer(overrides: [
      deviceControlActionsProvider.overrideWithValue(actions),
      deviceConnectionRuntimeCatalogProvider.overrideWithValue(_EmptyCatalog()),
      unityDeviceObservationsProvider.overrideWithValue(const []),
    ]);
    addTearDown(() { container.dispose(); unawaited(actions.states.close()); });
    final original = container.read(view);
    container.read(data.notifier).state++;
    expect(container.read(view), same(original));
    expect(container.read(unityDeviceCleanupTrackerProvider), same(original));
  });

  test('bridge.cleanup.cancel.waits-for-original-result', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final request = _Request();
      final record = tracker.cancel(request, target);
      expect(tracker.cancel(request, target), same(record));
      expect(request.cancelCalls, 1);
      request.cancelResult.complete(DeviceOutputCancelResult.alreadyCompleted);
      async.flushMicrotasks();
      expect(tracker.isIsolated(target), isTrue);
      request.requestResult.complete(const DeviceOutputCancelled());
      async.flushMicrotasks();
      expect(tracker.isIsolated(target), isFalse);
      unawaited(actions.states.close());
    });
  });

  test('bridge.cleanup.late-completion.checks-absolute-deadline', () {
    fakeAsync((async) {
      var now = 0;
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => now, onChanged: () {});
      final request = _Request();
      final cancel = tracker.cancel(request, target);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      final release = tracker.release(grant, baselineRevision: 1);
      // Clock advances independently of the timer queue.
      now = 2000;
      request.cancelResult.complete(DeviceOutputCancelResult.cancelled);
      actions.releaseResult.complete();
      async.flushMicrotasks();
      expect(cancel.unknown, isTrue);
      expect(cancel.callStatus, DeviceCleanupCallStatus.completed);
      expect(release.unknown, isTrue);
      expect(release.callStatus, DeviceCleanupCallStatus.completed);
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.cleanup.release.requires-binding-termination', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      final record = tracker.release(grant, baselineRevision: 4);
      expect(tracker.release(grant, baselineRevision: 4), same(record));
      expect(actions.releaseCalls, 1);
      actions.releaseResult.complete();
      async.flushMicrotasks();
      expect(record.callStatus, DeviceCleanupCallStatus.completed);
      expect(record.bindingEnded, isFalse);
      expect(tracker.isIsolated(target), isTrue);
      actions.states.add(const DeviceOutputControlState.idle(target, revision: 4));
      expect(record.bindingEnded, isFalse);
      actions.states.add(const DeviceOutputControlState.idle(target, revision: 5));
      expect(record.bindingEnded, isTrue);
      expect(tracker.isIsolated(target), isFalse);
      unawaited(actions.states.close());
    });
  });

  test('bridge.cleanup.timeout.isolates-only-exact-session', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      final record = tracker.release(grant, baselineRevision: 0);
      async.elapse(const Duration(seconds: 2));
      expect(record.unknown, isTrue);
      expect(tracker.isIsolated(target), isTrue);
      expect(tracker.isIsolated(const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2)), isFalse);
      actions.releaseResult.complete();
      actions.states.add(const DeviceOutputControlState.idle(target, revision: 1));
      async.flushMicrotasks();
      expect(tracker.isIsolated(target), isFalse);
      expect(record.unknown, isTrue);
      unawaited(actions.states.close());
    });
  });

  test('bridge.cleanup.safety-failure.retains-session-lock', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      final record = tracker.release(grant, baselineRevision: 0);
      actions.states.add(DeviceOutputControlState.revoked(target,
        DeviceOutputRevocationReason.safetyStopFailed, revision: 1));
      actions.releaseResult.complete();
      async.flushMicrotasks();
      expect(record.bindingEnded, isTrue);
      expect(record.safetyStopFailed, isTrue);
      expect(tracker.isIsolated(target), isTrue);
      unawaited(actions.states.close());
    });
  });

  test('bridge.cleanup.late-grant.remains-isolated-until-release', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final request = _Request();
      tracker.cancel(request, target);
      async.elapse(const Duration(seconds: 2));
      request.cancelResult.complete(DeviceOutputCancelResult.alreadyCompleted);
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      request.requestResult.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      expect(actions.releaseCalls, 1);
      expect(tracker.isIsolated(target), isTrue);
      expect(tracker.release(grant), same(tracker.release(grant)));
      expect(actions.releaseCalls, 1);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      actions.states.add(const DeviceOutputControlState.idle(target, revision: 2));
      actions.releaseResult.complete();
      async.flushMicrotasks();
      expect(tracker.isIsolated(target), isFalse);
      unawaited(actions.states.close());
    });
  });

  test('bridge.cleanup.initial-observation.does-not-infer-termination', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      final record = tracker.release(grant);
      actions.states.add(const DeviceOutputControlState.idle(target, revision: 5));
      actions.releaseResult.complete();
      async.flushMicrotasks();
      expect(record.bindingEnded, isFalse);
      expect(tracker.isIsolated(target), isTrue);
      tracker.sessionEnded(target);
      expect(record.bindingEnded, isTrue);
      expect(tracker.isIsolated(target), isFalse);
      unawaited(actions.states.close());
    });
  });

  test('bridge.cleanup.initial-safety-failure.retains-lock', () {
    fakeAsync((async) {
      final actions = _Actions();
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: () {});
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      final record = tracker.release(grant);
      actions.states.add(DeviceOutputControlState.revoked(target,
        DeviceOutputRevocationReason.safetyStopFailed, revision: 5));
      actions.releaseResult.complete();
      async.flushMicrotasks();
      tracker.sessionEnded(target);
      expect(record.safetyStopFailed, isTrue);
      expect(tracker.isIsolated(target), isTrue);
      unawaited(actions.states.close());
    });
  });

  test('bridge.cleanup.catalog.replacement-ends-exact-session', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      bridge.observeCatalogSessions({'a': 1});
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      final record = tracker.release(grant, baselineRevision: 0);
      actions.releaseResult.complete();
      async.flushMicrotasks();
      expect(bridge.cleanupRevision, greaterThan(0));
      bridge.observeCatalogSessions({'a': 1});
      expect(record.bindingEnded, isFalse);
      bridge.observeCatalogSessions({'a': 2});
      expect(record.bindingEnded, isTrue);
      expect(tracker.isIsolated(target), isFalse);
      expect(tracker.isIsolated(const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2)), isFalse);
      unawaited(actions.states.close());
    });
  });
}
