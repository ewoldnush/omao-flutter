import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';

void main() {
  test(
    'core.bluetooth.composition.registry-owns-independent-discovery-provider',
    () async {
      final discovery = _RecordingDiscovery();
      final manager = BleConnectionManager();
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionManagerProvider.overrideWithValue(manager),
          bleDeviceDiscoveryProvider.overrideWithValue(discovery),
        ],
      );
      addTearDown(() async {
        container.dispose();
        manager.dispose();
        await discovery.dispose();
      });

      final candidates = container
          .read(bleConnectionRegistryProvider)
          .discoverDevices(const BleScanRequest())
          .firstWhere((items) => items.isNotEmpty);
      await discovery.started.future;
      await Future<void>.delayed(Duration.zero);
      discovery.add(
        BleDiscoveredDevice(
          device: const BleDevice(id: 'device-1', name: 'OMAO-ONE', rssi: -40),
          advertisement: BleScanAdvertisement(
            deviceId: 'device-1',
            name: 'OMAO-ONE',
            rssi: -40,
          ),
          candidateProfiles: [],
        ),
      );

      expect((await candidates).single.device.id, 'device-1');
      expect(discovery.discoverCalls, 1);
      expect(discovery.stopCalls, 1);
    },
  );

  test(
    'core.bluetooth.composition.profile-catalog-is-shared-and-immutable',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final profiles = container.read(bleDeviceProfilesProvider);

      expect(profiles, hasLength(1));
      expect(profiles.single.id, 'omao.dual-motor.legacy-v1');
      expect(() => profiles.add(profiles.single), throwsUnsupportedError);
    },
  );
}

class _RecordingDiscovery implements BleDeviceDiscovery {
  final _controller = StreamController<List<BleDiscoveredDevice>>.broadcast();
  final started = Completer<void>();
  var discoverCalls = 0;
  var stopCalls = 0;

  @override
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request) async* {
    discoverCalls++;
    if (!started.isCompleted) started.complete();
    yield* _controller.stream;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  void add(BleDiscoveredDevice device) =>
      _controller.add(<BleDiscoveredDevice>[device]);

  Future<void> dispose() => _controller.close();
}
