import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/resonance/application/models/resonance_motor.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_motor_providers.dart';
import 'package:riverpod/riverpod.dart';

void main() {
  group('resonance.active-motors', () {
    test('maps-ready-products-to-stable-motor-order', () {
      final container = ProviderContainer(
        overrides: [
          deviceConnectionRuntimeCatalogProvider.overrideWithValue(
            _RuntimeCatalog([
              _connection(OmaoProductId.omaoMio),
              _connection(OmaoProductId.omaoOne),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);

      final motors = container.read(activeResonanceMotorsProvider);

      expect(motors.map((motor) => motor.id), [
        ResonanceMotorId.oneSwing,
        ResonanceMotorId.oneVibration,
        ResonanceMotorId.mioSuction,
      ]);
      expect(motors.map((motor) => motor.title), [
        'OMAO-ONE 摇摆',
        'OMAO-ONE 震动',
        'OMAO-MIO 吮吸',
      ]);
      expect(motors.last.isControlImplemented, isTrue);
    });

    test('returns-empty-when-runtime-catalog-has-no-ready-output', () {
      final container = ProviderContainer(
        overrides: [
          deviceConnectionRuntimeCatalogProvider.overrideWithValue(
            const _RuntimeCatalog([]),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(activeResonanceMotorsProvider), isEmpty);
    });

    test('updates-with-runtime-product-change', () {
      final runtimeConnections = StateProvider<List<DeviceRuntimeSnapshot>>(
        (ref) => [_connection(OmaoProductId.omaoOne)],
      );
      final container = ProviderContainer(
        overrides: [
          deviceConnectionRuntimeCatalogProvider.overrideWith(
            (ref) => _RuntimeCatalog(ref.watch(runtimeConnections)),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(
        container.read(activeResonanceMotorsProvider).map((motor) => motor.id),
        [ResonanceMotorId.oneSwing, ResonanceMotorId.oneVibration],
      );

      container.read(runtimeConnections.notifier).state = [
        _connection(OmaoProductId.omaoMio),
      ];

      expect(
        container.read(activeResonanceMotorsProvider).map((motor) => motor.id),
        [ResonanceMotorId.mioSuction],
      );
    });
  });

  group('resonance.motor-controls', () {
    test('keeps-mio-selection-and-intensity-independent-from-one', () {
      final container = ProviderContainer(
        overrides: [
          activeResonanceMotorsProvider.overrideWithValue(const [
            ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
          ]),
        ],
      );
      addTearDown(container.dispose);

      final initial =
          container
              .read(activeResonanceMotorControlsProvider)
              .requireValue
              .single;
      expect(initial.motor.id, ResonanceMotorId.mioSuction);
      expect(initial.selectedPreset?.name, '默认吮吸');
      expect(initial.intensity, 0);
      expect(initial.isOutputImplemented, isTrue);

      final notifier = container.read(
        mioControllerStateNotifierProvider.notifier,
      );
      expect(notifier.selectPreset('mio.suction.rhythm'), isTrue);
      expect(notifier.selectPreset('controller:1002'), isFalse);
      notifier.setStrength(123);

      final updated =
          container
              .read(activeResonanceMotorControlsProvider)
              .requireValue
              .single;
      expect(updated.selectedPresetId, 'mio.suction.rhythm');
      expect(updated.intensity, 100);
      expect(updated.candidates.map((candidate) => candidate.id), [
        'mio.suction.default',
        'mio.suction.rhythm',
      ]);
    });

    test('resets-mio-state-when-account-session-terminates', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final lifecycle = container.read(sessionLifecycleProvider);
      final notifier = container.read(
        mioControllerStateNotifierProvider.notifier,
      );

      lifecycle.beginSession('mio-user');
      expect(notifier.selectPreset('mio.suction.rhythm'), isTrue);
      notifier.setStrength(66);
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );

      final resetState = container.read(mioControllerStateNotifierProvider);
      expect(resetState.selectedPresetId, 'mio.suction.default');
      expect(resetState.intensity, 0);
      lifecycle.completeTermination(termination);
    });
  });
}

DeviceRuntimeSnapshot _connection(OmaoProductId product) {
  return DeviceRuntimeSnapshot(
    product: product,
    logicalDeviceId: product.storageCode,
    connectionSessionId: 1,
    displayName: product.storageCode,
    connectionState: DeviceConnectionState.ready,
    isOutputAvailable: true,
  );
}

class _RuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  const _RuntimeCatalog(this.devices);

  @override
  final List<DeviceRuntimeSnapshot> devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices => devices
      .where(
        (device) =>
            device.connectionState == DeviceConnectionState.ready &&
            device.isOutputAvailable,
      )
      .toList(growable: false);

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) =>
      devices
          .where((device) => device.logicalDeviceId == logicalDeviceId)
          .firstOrNull;

  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) {
    final runtime = deviceOf(logicalDeviceId);
    return runtime == null
        ? const DeviceConnectionUnavailable(
          reason: DeviceConnectionUnavailableReason.unknown,
          connectionSessionId: null,
        )
        : DeviceConnectionAvailable(runtime);
  }
}
