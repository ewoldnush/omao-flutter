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
import 'package:omao_app/features/resonance/application/providers/resonance_runtime_projection.dart';
import 'package:riverpod/riverpod.dart';

void main() {
  group('resonance.active-motors', () {
    test('maps-one-only-runtime-to-one-motors', () {
      final container = ProviderContainer(
        overrides: [
          deviceConnectionRuntimeCatalogProvider.overrideWithValue(
            _RuntimeCatalog([_connection(OmaoProductId.omaoOne)]),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(
        container.read(activeResonanceMotorsProvider).map((motor) => motor.id),
        [ResonanceMotorId.oneSwing, ResonanceMotorId.oneVibration],
      );
    });

    test('maps-mio-only-runtime-to-mio-motor', () {
      final container = ProviderContainer(
        overrides: [
          deviceConnectionRuntimeCatalogProvider.overrideWithValue(
            _RuntimeCatalog([_connection(OmaoProductId.omaoMio)]),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(
        container.read(activeResonanceMotorsProvider).map((motor) => motor.id),
        [ResonanceMotorId.mioSuction],
      );
    });

    test('groups-all-ready-runtimes-by-stable-product-order', () {
      final container = ProviderContainer(
        overrides: [
          deviceConnectionRuntimeCatalogProvider.overrideWithValue(
            _RuntimeCatalog([
              _connection(OmaoProductId.omaoMio, id: 'mio-a'),
              _connection(OmaoProductId.omaoOne, id: 'one-a'),
              _connection(OmaoProductId.omaoMio, id: 'mio-b'),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);

      final groups = container.read(resonanceReadyProductRuntimesProvider);

      expect(groups.map((group) => group.product), [
        OmaoProductId.omaoOne,
        OmaoProductId.omaoMio,
      ]);
      expect(groups[0].runtimes.map((runtime) => runtime.logicalDeviceId), [
        'one-a',
      ]);
      expect(groups[1].runtimes.map((runtime) => runtime.logicalDeviceId), [
        'mio-a',
        'mio-b',
      ]);
    });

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
        'ONE-摇摆',
        'ONE-震动',
        'MIO-吮吸',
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

    test('projects-mio-controller-selection-and-strength', () async {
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

      expect(
        container
            .read(mioControllerStateNotifierProvider.notifier)
            .selectPreset('official.vibration.2'),
        isTrue,
      );
      expect(
        container
            .read(mioControllerStateNotifierProvider.notifier)
            .setStrength(123),
        isTrue,
      );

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

    test('projects-one-controller-waveform-and-strength', () async {
      final candidates = _oneCandidates();
      final container = ProviderContainer(
        overrides: [
          activeResonanceMotorsProvider.overrideWithValue(const [
            ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
            ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
          ]),
          oneControllerPresetCandidatesProvider.overrideWith(
            (ref) async => candidates,
          ),
          mioControllerPresetCandidatesProvider.overrideWith(
            (ref) async => _mioCandidates(),
          ),
          oneControllerStateNotifierProvider.overrideWith(
            _SelectedOneControllerStateNotifier.new,
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(oneControllerPresetCandidatesProvider.future);

      final controls =
          container.read(activeResonanceMotorControlsProvider).requireValue;
      expect(
        controls[0].selectedPresetId,
        oneResonancePresetId(candidates.swing.last),
      );
      expect(
        controls[1].selectedPresetId,
        oneResonancePresetId(candidates.vibration.last),
      );
      expect(controls[0].intensity, 33);
      expect(controls[1].intensity, 66);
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

ControllerPresetCandidates _oneCandidates() {
  const swing = Waveform(
    id: 101,
    waveformKey: 'one.swing.1',
    name: 'ONE-摇摆一',
    channel: WaveformChannel.swing,
  );
  const vibration = Waveform(
    id: 102,
    waveformKey: 'one.vibration.1',
    name: 'ONE-震动一',
    channel: WaveformChannel.vibration,
  );
  return ControllerPresetCandidates(
    swingSlots: [
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: swing.id,
        ),
        waveform: swing,
      ),
    ],
    vibrationSlots: [
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: vibration.id,
        ),
        waveform: vibration,
      ),
    ],
  );
}

class _SelectedOneControllerStateNotifier extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() {
    final candidates = _oneCandidates();
    return OneControllerUiState(
      selectedSwingWaveform: candidates.swing.single,
      selectedVibrationWaveform: candidates.vibration.single,
      swingIntensity: 33,
      vibrationIntensity: 66,
    );
  }
}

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

DeviceRuntimeSnapshot _connection(OmaoProductId product, {String? id}) {
  return DeviceRuntimeSnapshot(
    product: product,
    logicalDeviceId: id ?? product.storageCode,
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
