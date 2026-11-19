import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';

void main() {
  test(
    'core.bluetooth.composition.registry-owns-independent-discovery-provider',
    () async {
      final discovery = _RecordingDiscovery();
      final container = ProviderContainer(
        overrides: <Override>[
          bleDeviceDiscoveryProvider.overrideWithValue(discovery),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });

      final candidates =
          container
              .read(bleConnectionRegistryProvider)
              .discoverDevices(const BleScanRequest())
              .where(
                (event) =>
                    event is BleDiscoveryCandidates &&
                    event.candidates.isNotEmpty,
              )
              .cast<BleDiscoveryCandidates>()
              .first;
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

      expect((await candidates).candidates.single.device.id, 'device-1');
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

      expect(profiles, hasLength(2));
      expect(
        profiles.map((profile) => profile.id),
        containsAll(<String>[
          'omao.dual-motor.legacy-v1',
          'omao.single-motor.v1',
        ]),
      );
      expect(() => profiles.add(profiles.first), throwsUnsupportedError);
    },
  );

  test('core.bluetooth.composition.injects-shared-output-router', () {
    final router = BleDeviceOutputRouter();
    final container = ProviderContainer(
      overrides: <Override>[
        bleDeviceOutputRouterProvider.overrideWithValue(router),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await router.dispose();
    });

    final manager =
        container.read(bleRegistryManagerFactoryProvider)()
            as BleConnectionManager;
    addTearDown(manager.dispose);

    expect(manager.outputRouter, same(router));
    expect(manager.managesOutputTargets, isFalse);
    expect(container.read(bleDeviceOutputRouterProvider), same(router));
    // Creating the Registry must consume the same composition-level router,
    // not recover one from the single-device Manager.
    expect(container.read(bleConnectionRegistryProvider), isNotNull);
  });

  test(
    'core.bluetooth.composition.registry-uses-manager-factory-not-legacy-manager',
    () {
      final observer = _ProviderCreationObserver();
      final container = ProviderContainer(
        observers: <ProviderObserver>[observer],
      );
      addTearDown(container.dispose);

      container.read(bleConnectionRegistryProvider);

      expect(observer.created, contains(bleRegistryManagerFactoryProvider));
    },
  );

  test(
    'core.bluetooth.composition.arbitrator-uses-router-not-legacy-manager',
    () {
      final observer = _ProviderCreationObserver();
      final container = ProviderContainer(
        observers: <ProviderObserver>[observer],
      );
      addTearDown(container.dispose);

      container.read(bleSignalArbitratorProvider);

      expect(observer.created, contains(bleDeviceOutputRouterProvider));
    },
  );

  test(
    'core.bluetooth.composition.production-arbitrator-and-factory-share-router-targets',
    () async {
      final router = BleDeviceOutputRouter();
      final transport = _Transport();
      final container = ProviderContainer(
        overrides: <Override>[
          bleDeviceOutputRouterProvider.overrideWithValue(router),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await router.dispose();
      });

      final manager =
          container.read(bleRegistryManagerFactoryProvider)()
              as BleConnectionManager;
      addTearDown(manager.dispose);
      final arbitrator = container.read(bleSignalArbitratorProvider);
      const target = BleDeviceOutputTarget(
        logicalDeviceId: 'confirmed-logical-device',
        connectionSessionId: 7,
      );
      await router.registerReadySession(
        target: target,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: transport,
      );

      arbitrator
        ..activateSessionOutput()
        ..replaceOutputTargets(<BleDeviceOutputTarget>[target])
        ..authorizeSource(SignalSource.preset)
        ..submitSignal(
          const BleSignal(
            swing: 30,
            vibration: 12,
            source: SignalSource.preset,
          ),
        );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(manager.outputRouter, same(router));
      expect(container.read(bleConnectionRegistryProvider), isNotNull);
      expect(transport.outputs, hasLength(1));
      expect(transport.outputs.single.payload.sublist(0, 2), <int>[30, 12]);
    },
  );

  test(
    'core.bluetooth.composition.shared-router-provider-disposal-cleans-targets',
    () async {
      final transport = _Transport();
      final container = ProviderContainer();
      final router = container.read(bleDeviceOutputRouterProvider);
      const target = BleDeviceOutputTarget(
        logicalDeviceId: 'confirmed-logical-device',
        connectionSessionId: 1,
      );
      await router.registerReadySession(
        target: target,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: transport,
      );

      container.dispose();
      await Future<void>.delayed(Duration.zero);

      expect(
        router.availabilityOf(target),
        DeviceOutputAvailability.unavailable,
      );
      expect(transport.outputSafetyFlags, contains(true));
    },
  );

  test(
    'core.bluetooth.composition.manager-factory.creates-independent-managers',
    () async {
      final router = BleDeviceOutputRouter();
      final container = ProviderContainer(
        overrides: <Override>[
          bleDeviceOutputRouterProvider.overrideWithValue(router),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await router.dispose();
      });

      final factory = container.read(bleRegistryManagerFactoryProvider);
      final first = factory() as BleConnectionManager;
      final second = factory() as BleConnectionManager;
      addTearDown(() {
        first.dispose();
        second.dispose();
      });

      expect(first, isNot(same(second)));
      expect(first.outputRouter, same(router));
      expect(second.outputRouter, same(router));
      expect(first.managesOutputTargets, isFalse);
      expect(second.managesOutputTargets, isFalse);
      expect(first.profileResolver, same(second.profileResolver));
      expect(first.platformDeviceFinder, same(second.platformDeviceFinder));
    },
  );

  test(
    'core.bluetooth.composition.manager-disposal-preserves-injected-router',
    () async {
      final router = BleDeviceOutputRouter();
      final manager = BleConnectionManager(outputRouter: router);
      addTearDown(router.dispose);

      manager.dispose();

      const target = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      await router.registerReadySession(
        target: target,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: _Transport(),
      );

      expect(router.availabilityOf(target), DeviceOutputAvailability.ready);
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

class _Transport implements BleDeviceOutputTransport {
  @override
  bool get hasActiveLink => true;

  @override
  bool get isConnected => true;

  final outputs = <BleDeviceOutput>[];
  final outputSafetyFlags = <bool>[];

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    outputs.add(output);
    outputSafetyFlags.add(isSafetyStop);
    return true;
  }
}

class _ProviderCreationObserver extends ProviderObserver {
  final created = <ProviderBase<Object?>>[];

  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) {
    created.add(provider);
  }
}
