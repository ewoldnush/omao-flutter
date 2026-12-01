import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/features/controller/application/models/mio_controller_preset.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/mio_controller_preset_providers.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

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
