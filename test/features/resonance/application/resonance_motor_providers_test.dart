import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/mio_controller_preset_providers.dart';
import 'package:omao_app/features/controller/application/models/mio_controller_preset.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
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
    test('mio-catalog-loading-blocks-controls', () async {
      final candidates = Completer<MioControllerPresetCandidates>();
      final container = ProviderContainer(
        overrides: [
          activeResonanceMotorsProvider.overrideWithValue(const [
            ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
          ]),
          mioControllerPresetCandidatesProvider.overrideWith(
            (ref) => candidates.future,
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(
        container.read(activeResonanceMotorControlsProvider).isLoading,
        isTrue,
      );

      candidates.complete(_mioCandidates());
      await container.read(mioControllerPresetCandidatesProvider.future);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(activeResonanceMotorControlsProvider).requireValue,
        hasLength(1),
      );
    });

    test('mio-catalog-error-propagates', () async {
      final container = ProviderContainer(
        overrides: [
          activeResonanceMotorsProvider.overrideWithValue(const [
            ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
          ]),
          mioControllerPresetCandidatesProvider.overrideWith(
            (ref) => Future<MioControllerPresetCandidates>.error(
              StateError('catalog blocked'),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(mioControllerPresetCandidatesProvider.future),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(Duration.zero);

      final controls = container.read(activeResonanceMotorControlsProvider);
      expect(controls.hasError, isTrue);
      expect(controls.error, isA<StateError>());
    });

    test('keeps-mio-selection-and-intensity-independent-from-one', () async {
      final container = ProviderContainer(
        overrides: [
          activeResonanceMotorsProvider.overrideWithValue(const [
            ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
          ]),
          mioControllerPresetCandidatesProvider.overrideWith(
            (ref) async => _mioCandidates(),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(mioControllerPresetCandidatesProvider.future);
      await Future<void>.delayed(Duration.zero);

      final initial =
          container
              .read(activeResonanceMotorControlsProvider)
              .requireValue
              .single;
      expect(initial.motor.id, ResonanceMotorId.mioSuction);
      expect(initial.selectedPreset, isNull);
      expect(initial.intensity, 0);
      expect(initial.isOutputImplemented, isTrue);

      final notifier = container.read(
        mioControllerStateNotifierProvider.notifier,
      );
      expect(notifier.selectPreset('official.vibration.2'), isTrue);
      expect(notifier.selectPreset('controller:1002'), isFalse);
      notifier.setStrength(123);

      final updated =
          container
              .read(activeResonanceMotorControlsProvider)
              .requireValue
              .single;
      expect(updated.selectedPresetId, 'official.vibration.2');
      expect(updated.intensity, 100);
      expect(updated.candidates.map((candidate) => candidate.id), [
        'official.vibration.1',
        'official.vibration.2',
      ]);
    });

    test('resets-mio-state-when-account-session-terminates', () async {
      final container = ProviderContainer(
        overrides: [
          mioControllerPresetCandidatesProvider.overrideWith(
            (ref) async => _mioCandidates(),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(mioControllerPresetCandidatesProvider.future);
      final lifecycle = container.read(sessionLifecycleProvider);
      final notifier = container.read(
        mioControllerStateNotifierProvider.notifier,
      );

      lifecycle.beginSession('mio-user');
      expect(notifier.selectPreset('official.vibration.2'), isTrue);
      notifier.setStrength(66);
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );

      final resetState = container.read(mioControllerStateNotifierProvider);
      expect(resetState.selectedPresetId, isNull);
      expect(resetState.intensity, 0);
      lifecycle.completeTermination(termination);
    });
  });
}

MioControllerPresetCandidates _mioCandidates() => MioControllerPresetCandidates(
  presets: [
    _mioPreset('official.vibration.1', '默认官方吮吸', 0),
    _mioPreset('official.vibration.2', '律动官方吮吸', 1),
  ],
);

ResolvedFavoriteSlotPreset _mioPreset(String key, String name, int index) {
  final waveform = Waveform(
    id: key.hashCode,
    waveformKey: key,
    officialKey: key,
    name: name,
    channel: WaveformChannel.vibration,
  );
  return ResolvedFavoriteSlotPreset(
    slot: FavoriteSlot(
      channel: WaveformChannel.vibration,
      page: 0,
      index: index,
      waveformId: waveform.id,
    ),
    waveform: waveform,
  );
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
