import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/models/mio_controller_preset.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/mio_controller_preset_providers.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  test(
    'controller.mio-candidates.committed-slots-project-official-presets',
    () async {
      final waveform = _waveform('official.vibration.pulse', '脉冲吮吸');
      final container = ProviderContainer(
        overrides: [
          waveformsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => [waveform]),
          favoriteSlotsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith(
            (ref) async => [
              FavoriteSlot(
                channel: WaveformChannel.vibration,
                page: 0,
                index: 0,
                waveformId: waveform.id,
              ),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);

      final candidates = await container.read(
        mioControllerPresetCandidatesProvider.future,
      );

      expect(candidates.presets, hasLength(1));
      expect(
        MioControllerPresetCandidates.idFor(candidates.presets.single),
        'official.vibration.pulse',
      );
      expect(candidates.presets.single.waveform.name, '脉冲吮吸');
    },
  );

  test(
    'controller.mio-candidates.ignores-slots-without-committed-waveforms',
    () async {
      final container = ProviderContainer(
        overrides: [
          waveformsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith(
            (ref) async => const <FavoriteSlot>[
              FavoriteSlot(
                channel: WaveformChannel.vibration,
                page: 0,
                index: 0,
                waveformId: 99,
              ),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);

      final candidates = await container.read(
        mioControllerPresetCandidatesProvider.future,
      );

      expect(candidates.presets, isEmpty);
    },
  );

  test(
    'controller.mio-candidates.scope-read-failure-never-publishes-seed',
    () async {
      final container = ProviderContainer(
        overrides: [
          waveformsForScopeProvider(ConfigurationScope.omaoMio).overrideWith(
            (ref) =>
                Future<List<Waveform>>.error(StateError('catalog blocked')),
          ),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(mioControllerPresetCandidatesProvider.future),
        throwsA(isA<StateError>()),
      );
      expect(
        container.read(mioControllerPresetCandidatesProvider).valueOrNull,
        isNull,
      );
    },
  );

  test(
    'controller.mio-candidates.committed-refresh-reprojects-presets',
    () async {
      final first = _waveform('official.vibration.first', '第一条官方吮吸');
      final second = _waveform('official.vibration.second', '第二条官方吮吸');
      final waveforms = StateProvider<List<Waveform>>((ref) => [first]);
      final slots = StateProvider<List<FavoriteSlot>>(
        (ref) => [_slotFor(first)],
      );
      final container = ProviderContainer(
        overrides: [
          waveformsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => ref.watch(waveforms)),
          favoriteSlotsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => ref.watch(slots)),
        ],
      );
      addTearDown(container.dispose);

      expect(
        (await container.read(
          mioControllerPresetCandidatesProvider.future,
        )).presets.map(MioControllerPresetCandidates.idFor),
        ['official.vibration.first'],
      );

      container.read(waveforms.notifier).state = [second];
      container.read(slots.notifier).state = [_slotFor(second)];

      expect(
        (await container.read(
          mioControllerPresetCandidatesProvider.future,
        )).presets.map(MioControllerPresetCandidates.idFor),
        ['official.vibration.second'],
      );
    },
  );

  test(
    'controller.mio-candidates.slot-read-failure-never-publishes-seed',
    () async {
      final container = ProviderContainer(
        overrides: [
          waveformsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => const <Waveform>[]),
          favoriteSlotsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith(
            (ref) =>
                Future<List<FavoriteSlot>>.error(StateError('slots blocked')),
          ),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(mioControllerPresetCandidatesProvider.future),
        throwsA(isA<StateError>()),
      );
      expect(
        container.read(mioControllerPresetCandidatesProvider).valueOrNull,
        isNull,
      );
    },
  );

  test(
    'controller.mio-state.committed-refresh-clears-stale-selection',
    () async {
      final first = _waveform('official.vibration.first', '第一条官方吮吸');
      final second = _waveform('official.vibration.second', '第二条官方吮吸');
      final slots = StateProvider<List<FavoriteSlot>>(
        (ref) => [_slotFor(first), _slotFor(second, index: 1)],
      );
      final container = ProviderContainer(
        overrides: [
          waveformsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => [first, second]),
          favoriteSlotsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => ref.watch(slots)),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(
        mioControllerStateNotifierProvider.notifier,
      );

      await container.read(mioControllerPresetCandidatesProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(notifier.selectPreset('official.vibration.second'), isTrue);
      notifier.setStrength(66);

      container.read(slots.notifier).state = [_slotFor(first)];
      await container.read(mioControllerPresetCandidatesProvider.future);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(mioControllerStateNotifierProvider);
      expect(state.selectedPresetId, 'official.vibration.first');
      expect(state.intensity, 0);
    },
  );

  test(
    'controller.mio-state.strength-off-and-loading-refresh-preserve-committed-selection',
    () async {
      final first = _waveform('official.vibration.first', '第一条官方吮吸');
      final second = _waveform('official.vibration.second', '第二条官方吮吸');
      final reload = Completer<MioControllerPresetCandidates>();
      var reads = 0;
      final container = ProviderContainer(
        overrides: [
          mioControllerPresetCandidatesProvider.overrideWith((ref) async {
            reads++;
            if (reads == 1) {
              return MioControllerPresetCandidates(
                presets: [_resolved(first), _resolved(second, index: 1)],
              );
            }
            return reload.future;
          }),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(
        mioControllerStateNotifierProvider.notifier,
      );

      await container.read(mioControllerPresetCandidatesProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(notifier.selectPreset('official.vibration.second'), isTrue);
      notifier.setStrength(66);
      notifier.setStrength(0);

      final afterStrengthOff = container.read(
        mioControllerStateNotifierProvider,
      );
      expect(afterStrengthOff.selectedPresetId, 'official.vibration.second');
      expect(afterStrengthOff.intensity, 0);

      container.invalidate(mioControllerPresetCandidatesProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final whileLoading = container.read(mioControllerStateNotifierProvider);
      expect(whileLoading.selectedPresetId, 'official.vibration.second');
      expect(whileLoading.intensity, 0);

      reload.complete(
        MioControllerPresetCandidates(
          presets: [_resolved(first), _resolved(second, index: 1)],
        ),
      );
      await container.read(mioControllerPresetCandidatesProvider.future);
      await Future<void>.delayed(Duration.zero);

      final reloaded = container.read(mioControllerStateNotifierProvider);
      expect(reloaded.selectedPresetId, 'official.vibration.second');
      expect(reloaded.intensity, 0);
    },
  );

  test(
    'controller.mio-state.error-refresh-preserves-committed-selection',
    () async {
      final first = _waveform('official.vibration.first', '第一条官方吮吸');
      final second = _waveform('official.vibration.second', '第二条官方吮吸');
      var reads = 0;
      final container = ProviderContainer(
        overrides: [
          mioControllerPresetCandidatesProvider.overrideWith((ref) async {
            reads++;
            if (reads == 1) {
              return MioControllerPresetCandidates(
                presets: [_resolved(first), _resolved(second, index: 1)],
              );
            }
            throw StateError('catalog reload failed');
          }),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(
        mioControllerStateNotifierProvider.notifier,
      );

      await container.read(mioControllerPresetCandidatesProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(notifier.selectPreset('official.vibration.second'), isTrue);
      notifier.setStrength(66);

      container.invalidate(mioControllerPresetCandidatesProvider);
      await expectLater(
        container.read(mioControllerPresetCandidatesProvider.future),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);

      final afterError = container.read(mioControllerStateNotifierProvider);
      expect(afterError.selectedPresetId, 'official.vibration.second');
      expect(afterError.intensity, 66);
    },
  );

  test(
    'controller.mio-state.output-stop-pending-preserves-selection',
    () async {
      final first = _waveform('official.vibration.first', '第一条官方吮吸');
      final second = _waveform('official.vibration.second', '第二条官方吮吸');
      final selectedContext = StateProvider<ControllerSelectedDeviceContext>(
        (ref) => _mioContext(available: true),
      );
      final container = ProviderContainer(
        overrides: [
          controllerProductDeviceContextProvider(
            OmaoProductId.omaoMio,
          ).overrideWith((ref) => ref.watch(selectedContext)),
          mioControllerPresetCandidatesProvider.overrideWith(
            (ref) async => MioControllerPresetCandidates(
              presets: [_resolved(first), _resolved(second, index: 5)],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(
        mioControllerStateNotifierProvider.notifier,
      );

      await container.read(mioControllerPresetCandidatesProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(
        notifier.selectPreset(
          'official.vibration.second',
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
        ),
        isTrue,
      );
      expect(
        notifier.selectPage(1, logicalDeviceId: 'mio', connectionSessionId: 1),
        isTrue,
      );
      notifier.setStrength(66, logicalDeviceId: 'mio', connectionSessionId: 1);
      notifier.setStrength(0, logicalDeviceId: 'mio', connectionSessionId: 1);

      container.read(selectedContext.notifier).state = _mioContext(
        available: false,
        unavailableReason: DeviceTargetUnavailableReason.outputStopping,
      );
      await Future<void>.delayed(Duration.zero);

      final stopping = container.read(mioControllerStateNotifierProvider);
      expect(stopping.selectedPresetId, 'official.vibration.second');
      expect(stopping.selectedPage, 1);
      expect(stopping.intensity, 0);
      expect(stopping.isSelectedTarget, isFalse);

      container.read(selectedContext.notifier).state = _mioContext(
        available: true,
      );
      await Future<void>.delayed(Duration.zero);

      final resumed = container.read(mioControllerStateNotifierProvider);
      expect(resumed.selectedPresetId, 'official.vibration.second');
      expect(resumed.selectedPage, 1);
      expect(resumed.intensity, 0);
      expect(resumed.isSelectedTarget, isTrue);
    },
  );

  test('controller.mio-state.output-unavailable.resets-local-state', () async {
    final first = _waveform('official.vibration.first', '第一条官方吮吸');
    final second = _waveform('official.vibration.second', '第二条官方吮吸');
    final selectedContext = StateProvider<ControllerSelectedDeviceContext>(
      (ref) => _mioContext(available: true),
    );
    final container = ProviderContainer(
      overrides: [
        controllerProductDeviceContextProvider(
          OmaoProductId.omaoMio,
        ).overrideWith((ref) => ref.watch(selectedContext)),
        mioControllerPresetCandidatesProvider.overrideWith(
          (ref) async => MioControllerPresetCandidates(
            presets: [_resolved(first), _resolved(second, index: 5)],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerStateNotifierProvider.notifier,
    );

    await container.read(mioControllerPresetCandidatesProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(
      notifier.selectPreset(
        'official.vibration.second',
        logicalDeviceId: 'mio',
        connectionSessionId: 1,
      ),
      isTrue,
    );
    notifier.setStrength(66, logicalDeviceId: 'mio', connectionSessionId: 1);

    container.read(selectedContext.notifier).state = _mioContext(
      available: false,
      unavailableReason: DeviceTargetUnavailableReason.outputUnavailable,
    );
    await Future<void>.delayed(Duration.zero);

    final unavailable = container.read(mioControllerStateNotifierProvider);
    expect(unavailable, const MioControllerUiState());
  });
}

Waveform _waveform(String key, String name) => Waveform(
  id: key.hashCode,
  waveformKey: key,
  officialKey: key,
  name: name,
  channel: WaveformChannel.vibration,
);

FavoriteSlot _slotFor(Waveform waveform, {int index = 0}) => FavoriteSlot(
  channel: WaveformChannel.vibration,
  page: 0,
  index: index,
  waveformId: waveform.id,
);

ResolvedFavoriteSlotPreset _resolved(Waveform waveform, {int index = 0}) =>
    ResolvedFavoriteSlotPreset(
      slot: _slotFor(waveform, index: index),
      waveform: waveform,
    );

ControllerSelectedDeviceContext _mioContext({
  required bool available,
  DeviceTargetUnavailableReason unavailableReason =
      DeviceTargetUnavailableReason.outputUnavailable,
}) {
  const target = DeviceSignalControlTarget(
    logicalDeviceId: 'mio',
    connectionSessionId: 1,
  );
  return ControllerSelectedDeviceContext(
    logicalDeviceId: 'mio',
    runtime: const DeviceRuntimeSnapshot(
      logicalDeviceId: 'mio',
      connectionSessionId: 1,
      connectionState: DeviceConnectionState.ready,
      displayName: 'MIO',
      isOutputAvailable: true,
      product: OmaoProductId.omaoMio,
    ),
    target:
        available
            ? const DeviceTargetAvailable(
              target: target,
              product: OmaoProductId.omaoMio,
            )
            : DeviceTargetUnavailable(unavailableReason),
    context: null,
  );
}
