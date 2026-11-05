import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/providers/connected_omao_product_connections_provider.dart';
import 'package:omao_app/features/resonance/application/models/resonance_motor.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_motor_providers.dart';
import 'package:riverpod/riverpod.dart';

void main() {
  group('resonance.active-motors', () {
    test('maps-ready-products-to-stable-motor-order', () {
      final container = ProviderContainer(
        overrides: [
          connectedOmaoProductConnectionsProvider.overrideWithValue(
            AsyncData([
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

    test('returns-empty-while-runtime-connections-are-unavailable', () {
      final loading = ProviderContainer(
        overrides: [
          connectedOmaoProductConnectionsProvider.overrideWithValue(
            const AsyncLoading(),
          ),
        ],
      );
      final failed = ProviderContainer(
        overrides: [
          connectedOmaoProductConnectionsProvider.overrideWithValue(
            AsyncError(StateError('registry unavailable'), StackTrace.empty),
          ),
        ],
      );
      addTearDown(loading.dispose);
      addTearDown(failed.dispose);

      expect(loading.read(activeResonanceMotorsProvider), isEmpty);
      expect(failed.read(activeResonanceMotorsProvider), isEmpty);
    });

    test('updates-with-runtime-product-change', () {
      final runtimeConnections =
          StateProvider<AsyncValue<List<ConnectedOmaoProductConnection>>>(
            (ref) => AsyncData([_connection(OmaoProductId.omaoOne)]),
          );
      final container = ProviderContainer(
        overrides: [
          connectedOmaoProductConnectionsProvider.overrideWith(
            (ref) => ref.watch(runtimeConnections),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(
        container.read(activeResonanceMotorsProvider).map((motor) => motor.id),
        [ResonanceMotorId.oneSwing, ResonanceMotorId.oneVibration],
      );

      container.read(runtimeConnections.notifier).state = AsyncData([
        _connection(OmaoProductId.omaoMio),
      ]);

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
      expect(initial.isOutputImplemented, isFalse);

      final notifier = container.read(
        mioSuctionPresetNotifierProvider.notifier,
      );
      expect(notifier.applySelection('mio.suction.rhythm'), isTrue);
      expect(notifier.applySelection('controller:1002'), isFalse);
      notifier.setIntensity(123);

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
        mioSuctionPresetNotifierProvider.notifier,
      );

      lifecycle.beginSession('mio-user');
      expect(notifier.applySelection('mio.suction.rhythm'), isTrue);
      notifier.setIntensity(66);
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );

      final resetState = container.read(mioSuctionPresetNotifierProvider);
      expect(resetState.selectedPresetId, 'mio.suction.default');
      expect(resetState.intensity, 0);
      lifecycle.completeTermination(termination);
    });
  });
}

ConnectedOmaoProductConnection _connection(OmaoProductId product) {
  final profileId = switch (product) {
    OmaoProductId.omaoOne => OmaoOneBleProfileConfiguration.profileId,
    OmaoProductId.omaoMio => OmaoMioBleProfileConfiguration.profileId,
  };
  return ConnectedOmaoProductConnection(
    product: product,
    connection: BleManagedConnection(
      logicalDeviceId: product.storageCode,
      platformDeviceId: 'platform-${product.storageCode}',
      identityType: BleLogicalDeviceIdentityType.platformDeviceId,
      connectionSessionId: 1,
      state: BleConnectionState.ready,
      displayName: product.storageCode,
      isOutputAvailable: true,
      deviceInfo: const {},
      serialNumber: null,
      connectionRecord: BleConnectionRecordContext(
        profileId: profileId,
        connectionSessionId: 1,
        connectedAt: DateTime.utc(2026, 1, 1),
      ),
    ),
  );
}
