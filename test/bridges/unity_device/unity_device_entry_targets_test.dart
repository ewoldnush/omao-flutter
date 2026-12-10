import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

final class _Catalog implements DeviceConnectionRuntimeCatalog {
  const _Catalog(this.devices);
  @override
  final List<DeviceRuntimeSnapshot> devices;
  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices =>
      devices.where((item) => item.isOutputAvailable).toList();
  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) {
    for (final device in devices) {
      if (device.logicalDeviceId == logicalDeviceId) return device;
    }
    return null;
  }
  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) =>
      throw UnimplementedError();
}

DeviceRuntimeSnapshot _device(String id, int session, DeviceConnectionState state, {bool output = false}) =>
    DeviceRuntimeSnapshot(
      logicalDeviceId: id,
      connectionSessionId: session,
      connectionState: state,
      displayName: id,
      isOutputAvailable: output,
      product: null,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bridge.entry-targets.capture.excludes-unconfirmed-sessions', () {
    final source = StateProvider<List<DeviceRuntimeSnapshot>>((ref) => [
      _device('connected', 1, DeviceConnectionState.ready),
      _device('recovering', 2, DeviceConnectionState.reconnecting),
      _device('disconnecting', 3, DeviceConnectionState.disconnecting),
    ]);
    final container = ProviderContainer(overrides: [
      deviceConnectionRuntimeCatalogProvider.overrideWith((ref) => _Catalog(ref.watch(source))),
      deviceSessionCapabilityProvider('connected').overrideWith((ref) => null),
    ]);
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider)..beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    final visit = UnityDeviceVisit(sessionGeneration: lifecycle.generation, token: 1);
    expect(bridge.beginVisit(visit), isTrue);
    expect(bridge.entryTargets, [(logicalDeviceId: 'connected', connectionSessionId: 1)]);
    expect(() => bridge.entryTargets.clear(), throwsUnsupportedError);
  });

  test('bridge.entry-targets.next-entry.captures-current-sessions', () {
    final source = StateProvider<List<DeviceRuntimeSnapshot>>((ref) => [
      _device('a', 1, DeviceConnectionState.ready),
    ]);
    final container = ProviderContainer(overrides: [
      deviceConnectionRuntimeCatalogProvider.overrideWith((ref) => _Catalog(ref.watch(source))),
      deviceSessionCapabilityProvider('a').overrideWith((ref) => null),
      deviceSessionCapabilityProvider('b').overrideWith((ref) => null),
    ]);
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider)..beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    final visit = UnityDeviceVisit(sessionGeneration: lifecycle.generation, token: 1);
    bridge.beginVisit(visit);
    final original = bridge.entryTargets;
    container.read(source.notifier).state = [
      _device('a', 2, DeviceConnectionState.ready),
      _device('b', 1, DeviceConnectionState.ready),
    ];
    expect(bridge.beginVisit(visit), isTrue);
    expect(bridge.entryTargets, [(logicalDeviceId: 'a', connectionSessionId: 1)]);
    expect(bridge.nextStory(visit), isTrue);
    expect(bridge.entryTargets, [
      (logicalDeviceId: 'a', connectionSessionId: 2),
      (logicalDeviceId: 'b', connectionSessionId: 1),
    ]);
    expect(original, [(logicalDeviceId: 'a', connectionSessionId: 1)]);
    expect(bridge.endVisit(visit), isTrue);
    expect(bridge.entryTargets, isEmpty);
  });

  test('bridge.entry-targets.catalog-change.tracks-current-sessions', () async {
    final source = StateProvider<List<DeviceRuntimeSnapshot>>((ref) => [
      _device('a', 1, DeviceConnectionState.ready),
    ]);
    final container = ProviderContainer(overrides: [
      deviceConnectionRuntimeCatalogProvider.overrideWith((ref) => _Catalog(ref.watch(source))),
      deviceSessionCapabilityProvider('a').overrideWith((ref) => null),
      deviceSessionCapabilityProvider('b').overrideWith((ref) => null),
    ]);
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider)..beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    final visit = UnityDeviceVisit(sessionGeneration: lifecycle.generation, token: 1);
    bridge.beginVisit(visit);
    container.read(source.notifier).state = [
      _device('a', 2, DeviceConnectionState.ready),
      _device('b', 1, DeviceConnectionState.ready),
    ];
    await container.pump();
    expect(bridge.connectedTargets, [
      (logicalDeviceId: 'a', connectionSessionId: 2),
      (logicalDeviceId: 'b', connectionSessionId: 1),
    ]);
    expect(bridge.entryTargets, [(logicalDeviceId: 'a', connectionSessionId: 1)]);
    container.read(source.notifier).state = [
      _device('a', 2, DeviceConnectionState.reconnecting),
    ];
    await container.pump();
    expect(bridge.connectedTargets, isEmpty);
    expect(bridge.entryTargets, [(logicalDeviceId: 'a', connectionSessionId: 1)]);
  });

  test('bridge.lifecycle.catalog-rebuild.preserves-publisher-and-pump', () async {
    final source = StateProvider<List<DeviceRuntimeSnapshot>>((ref) => [
      _device('a', 1, DeviceConnectionState.ready),
    ]);
    final storage = StateProvider<int>((ref) => 0);
    final dataService = Provider<UnityCommunicationCoordinator>((ref) {
      ref.watch(storage);
      return ref.read(unityDeviceCommunicationProvider);
    });
    final container = ProviderContainer(overrides: [
      deviceConnectionRuntimeCatalogProvider.overrideWith((ref) => _Catalog(ref.watch(source))),
      deviceSessionCapabilityProvider('a').overrideWith((ref) => null),
    ]);
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider)..beginSession('a');
    final coordinator = container.read(dataService);
    final bridge = container.read(unityDeviceBridgeProvider);
    final publisher = bridge.availabilityPublisher;
    final pump = coordinator.pump;
    bridge.beginVisit(UnityDeviceVisit(sessionGeneration: lifecycle.generation, token: 1));
    final snapshot = publisher.latest;
    expect(snapshot, isNotNull);
    expect(pump.inFlightCount, 0);
    container.read(storage.notifier).state++;
    container.read(source.notifier).state = [
      _device('a', 2, DeviceConnectionState.ready),
    ];
    await container.pump();
    expect(container.read(dataService), same(coordinator));
    expect(container.read(unityDeviceBridgeProvider), same(bridge));
    expect(bridge.availabilityPublisher, same(publisher));
    expect(coordinator.pump, same(pump));
    expect(bridge.connectedTargets.single.connectionSessionId, 2);
    expect(pump.inFlightCount, 0);
  });
}
