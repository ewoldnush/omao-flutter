import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_preparation_lifecycle.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

final class _Catalog implements DeviceConnectionRuntimeCatalog {
  const _Catalog(this.devices);
  @override
  final List<DeviceRuntimeSnapshot> devices;
  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices => devices.where((d) => d.isOutputAvailable).toList();
  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) {
    for (final device in devices) {
      if (device.logicalDeviceId == logicalDeviceId) return device;
    }
    return null;
  }
  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) => throw UnimplementedError();
}

DeviceRuntimeSnapshot _device(int session) => DeviceRuntimeSnapshot(
  logicalDeviceId: 'a', connectionSessionId: session,
  connectionState: DeviceConnectionState.ready, displayName: 'a',
  isOutputAvailable: true, product: OmaoProductId.omaoMio,
);

final class _Request implements DeviceOutputRequest {
  final completion = Completer<DeviceOutputGrantResult>();
  int cancels = 0;
  @override
  Future<DeviceOutputGrantResult> get result => completion.future;
  @override
  Future<DeviceOutputCancelResult> cancel() async { cancels++; return DeviceOutputCancelResult.cancelled; }
}

final class _Actions implements DeviceControlActions {
  final requests = <int, _Request>{};
  final releases = <DeviceOutputGrant>[];
  final states = StreamController<DeviceOutputControlState>.broadcast(sync: true);
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId, required int connectionSessionId,
      required DeviceOutputOwner owner, required String requestId}) =>
    requests[connectionSessionId] = _Request();
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async { releases.add(grant); }
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) => states.stream.where((state) =>
        state.target.logicalDeviceId == logicalDeviceId && state.target.connectionSessionId == connectionSessionId);
}

final class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async => const DeviceOutputSubmissionResult.accepted();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bridge.preparation.container-dispose.ignores-late-cleanup-callbacks', () async {
    final actions = _Actions();
    final container = ProviderContainer(overrides: [
      deviceConnectionRuntimeCatalogProvider.overrideWithValue(_Catalog([_device(1)])),
      deviceControlActionsProvider.overrideWithValue(actions),
      deviceSessionCapabilityProvider('a').overrideWith((ref) => UnityDeviceCapabilitySnapshot(
        logicalDeviceId: 'a', connectionSessionId: 1, capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.swing})),
      deviceTargetProvider('a').overrideWith((ref) => const DeviceTargetAvailable(
        target: DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1),
        product: OmaoProductId.omaoMio)),
    ]);
    final account = container.read(sessionLifecycleProvider)..beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    container.read(unityPreparationLifecycleProvider).enable();
    final visit = UnityDeviceVisit(sessionGeneration: account.generation, token: 1);
    bridge.beginVisit(visit);
    await container.pump();
    final request = actions.requests[1]!;
    final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
      target: const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1),
      owner: DeviceOutputOwner.story, output: _Output());
    request.completion.complete(DeviceOutputGranted(grant));
    await container.pump();
    actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
    await container.pump();
    expect(bridge.readyOutputs.single.grant, same(grant));
    container.dispose();
    await Future<void>.value();
    await Future<void>.value();
    var invoked = false;
    bridge.dispatchAsyncEvent(() => invoked = true);
    expect(invoked, isFalse);
    expect(bridge.beginVisit(visit), isFalse);
    await actions.states.close();
  });

  test('bridge.preparation.catalog-replacement.retains-original-result-identity', () async {
    final actions = _Actions();
    final source = StateProvider<List<DeviceRuntimeSnapshot>>((ref) => [_device(1)]);
    final container = ProviderContainer(overrides: [
      deviceConnectionRuntimeCatalogProvider.overrideWith((ref) => _Catalog(ref.watch(source))),
      deviceControlActionsProvider.overrideWithValue(actions),
      deviceSessionCapabilityProvider('a').overrideWith((ref) {
        final device = ref.watch(source).single;
        return UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: device.connectionSessionId,
          capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      }),
      deviceTargetProvider('a').overrideWith((ref) {
        final device = ref.watch(source).single;
        return DeviceTargetAvailable(target: DeviceSignalControlTarget(logicalDeviceId: 'a',
          connectionSessionId: device.connectionSessionId), product: OmaoProductId.omaoMio);
      }),
    ]);
    addTearDown(() { container.dispose(); unawaited(actions.states.close()); });
    final account = container.read(sessionLifecycleProvider)..beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    final preparations = container.read(unityPreparationLifecycleProvider);
    preparations.enable();
    final visit = UnityDeviceVisit(sessionGeneration: account.generation, token: 1);
    bridge.beginVisit(visit);
    await container.pump();
    expect(actions.requests.keys, contains(1));
    final oldRequest = actions.requests[1]!;
    container.read(source.notifier).state = [_device(2)];
    await container.pump();
    expect(oldRequest.cancels, 1);
    expect(actions.requests.keys, contains(2));
    final old = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
      target: const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1),
      owner: DeviceOutputOwner.story, output: _Output());
    oldRequest.completion.complete(DeviceOutputGranted(old));
    await container.pump();
    final oldRecord = preparations.preparations.grantLedger.grants.single;
    expect(oldRecord.grant, same(old));
    expect(oldRecord.bindingEnded, isTrue);
    expect(actions.releases, isEmpty);
    final current = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
      target: const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 2),
      owner: DeviceOutputOwner.story, output: _Output());
    actions.requests[2]!.completion.complete(DeviceOutputGranted(current));
    await container.pump();
    actions.states.add(DeviceOutputControlState.granted(current, revision: 1));
    await container.pump();
    expect(bridge.readyOutputs.single.grant, same(current));
    bridge.endVisit(visit);
    await container.pump();
    expect(actions.releases, [same(current)]);
    expect(bridge.readyOutputs, isEmpty);
  });

  test('bridge.preparation.catalog-exit.does-not-release-ended-session', () async {
    final actions = _Actions();
    final source = StateProvider<List<DeviceRuntimeSnapshot>>((ref) => [_device(1)]);
    final container = ProviderContainer(overrides: [
      deviceConnectionRuntimeCatalogProvider.overrideWith((ref) => _Catalog(ref.watch(source))),
      deviceControlActionsProvider.overrideWithValue(actions),
      deviceSessionCapabilityProvider('a').overrideWith((ref) {
        final device = ref.watch(source).single;
        return UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: device.connectionSessionId,
          capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      }),
      deviceTargetProvider('a').overrideWith((ref) {
        final device = ref.watch(source).single;
        return DeviceTargetAvailable(target: DeviceSignalControlTarget(logicalDeviceId: 'a',
          connectionSessionId: device.connectionSessionId), product: OmaoProductId.omaoMio);
      }),
    ]);
    addTearDown(() { container.dispose(); unawaited(actions.states.close()); });
    final account = container.read(sessionLifecycleProvider)..beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    final lifecycle = container.read(unityPreparationLifecycleProvider);
    lifecycle.enable();
    final visit = UnityDeviceVisit(sessionGeneration: account.generation, token: 1);
    bridge.beginVisit(visit);
    await container.pump();
    final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
      target: const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1),
      owner: DeviceOutputOwner.story, output: _Output());
    actions.requests[1]!.completion.complete(DeviceOutputGranted(grant));
    await container.pump();
    actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
    await container.pump();
    expect(bridge.readyOutputs.single.grant, same(grant));
    // Catalog is already authoritative even before its listeners are pumped.
    container.read(source.notifier).state = [_device(2)];
    bridge.endVisit(visit);
    await container.pump();
    expect(actions.releases, isEmpty);
    expect(lifecycle.preparations.grantLedger.grants.single.bindingEnded, isTrue);
    expect(bridge.readyOutputs, isEmpty);
    expect(actions.requests.keys, isNot(contains(2)));
  });

  test('bridge.preparation.account-switch.isolates-late-old-grant', () async {
    final actions = _Actions();
    final source = StateProvider<List<DeviceRuntimeSnapshot>>((ref) => [_device(1)]);
    final container = ProviderContainer(overrides: [
      deviceConnectionRuntimeCatalogProvider.overrideWith((ref) => _Catalog(ref.watch(source))),
      deviceControlActionsProvider.overrideWithValue(actions),
      deviceSessionCapabilityProvider('a').overrideWith((ref) {
        final device = ref.watch(source).single;
        return UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: device.connectionSessionId,
          capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      }),
      deviceTargetProvider('a').overrideWith((ref) {
        final device = ref.watch(source).single;
        return DeviceTargetAvailable(target: DeviceSignalControlTarget(logicalDeviceId: 'a',
          connectionSessionId: device.connectionSessionId), product: OmaoProductId.omaoMio);
      }),
    ]);
    addTearDown(() { container.dispose(); unawaited(actions.states.close()); });
    final account = container.read(sessionLifecycleProvider)..beginSession('first');
    final bridge = container.read(unityDeviceBridgeProvider);
    final lifecycle = container.read(unityPreparationLifecycleProvider);
    lifecycle.enable();
    final first = UnityDeviceVisit(sessionGeneration: account.generation, token: 1);
    bridge.beginVisit(first);
    await container.pump();
    final oldRequest = actions.requests[1]!;
    account.beginSession('second');
    final second = UnityDeviceVisit(sessionGeneration: account.generation, token: 2);
    bridge.beginVisit(second);
    await container.pump();
    expect(oldRequest.cancels, 1);
    expect(actions.requests[1], same(oldRequest));
    final old = DeviceOutputGrant.internal(id: DeviceOutputGrantId(),
      target: const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1),
      owner: DeviceOutputOwner.story, output: _Output());
    oldRequest.completion.complete(DeviceOutputGranted(old));
    await container.pump();
    expect(lifecycle.preparations.grantLedger.grants.single.visit.sessionGeneration, first.sessionGeneration);
    expect(bridge.visit?.sessionGeneration, second.sessionGeneration);
    expect(bridge.readyOutputs, isEmpty);
    expect(actions.releases, isEmpty);
    actions.states.add(DeviceOutputControlState.granted(old, revision: 1));
    await container.pump();
    expect(actions.releases, [same(old)]);
    expect(bridge.readyOutputs, isEmpty);
  });
}
