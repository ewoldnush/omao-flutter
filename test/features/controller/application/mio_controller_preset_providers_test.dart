import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omao_app/features/controller/application/models/mio_controller_preset.dart';
import 'package:omao_app/features/controller/application/providers/mio_controller_preset_providers.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

void main() {
  test('controller.mio-candidates.defaults.expose-safe-presets', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final snapshot = container.read(mioControllerPresetCandidatesProvider);

    expect(snapshot.revision, 0);
    expect(snapshot.presets, hasLength(2));
    expect(snapshot.contains('official.vibration.1'), isFalse);
  });

  test('controller.mio-candidates.replace.accepts-new-revision', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );

    final replaced = notifier.replaceCandidates(
      revision: 1,
      presets: [_preset('official.vibration.pulse', '脉冲吮吸')],
    );

    expect(replaced, isTrue);
    final snapshot = container.read(mioControllerPresetCandidatesProvider);
    expect(snapshot.presets.map(MioControllerPresetCandidates.idFor), [
      'official.vibration.pulse',
    ]);
    expect(snapshot.presets.single.waveform.name, '脉冲吮吸');
  });

  test('controller.mio-candidates.replace.rejects-stale-revision', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );
    notifier.replaceCandidates(
      revision: 3,
      presets: [_preset('official.vibration.pulse', '脉冲吮吸')],
    );

    final replaced = notifier.replaceCandidates(
      revision: 2,
      presets: [_preset('official.vibration.old', '旧候选')],
    );

    expect(replaced, isFalse);
    expect(
      MioControllerPresetCandidates.idFor(
        container.read(mioControllerPresetCandidatesProvider).presets.single,
      ),
      'official.vibration.pulse',
    );
  });

  test(
    'controller.mio-candidates.replace.rejects-without-current-target-session',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(
        mioControllerPresetCandidatesProvider.notifier,
      );

      expect(
        notifier.replaceCandidates(
          revision: 1,
          presets: [_preset('official.vibration.late', '迟到候选')],
          logicalDeviceId: 'mio',
          connectionSessionId: 9,
        ),
        isFalse,
      );
      expect(container.read(mioControllerPresetCandidatesProvider).revision, 0);
    },
  );

  test('controller.mio-candidates.replace.rejects-invalid-atomically', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );

    final replaced = notifier.replaceCandidates(
      revision: 1,
      presets: [
        _preset('official.vibration.duplicate', '重复候选'),
        _preset('official.vibration.duplicate', '重复候选 2'),
      ],
    );

    expect(replaced, isFalse);
    expect(container.read(mioControllerPresetCandidatesProvider).revision, 0);
    expect(
      container.read(mioControllerPresetCandidatesProvider).presets.length,
      2,
    );
  });

  test('controller.mio-candidates.replace.rejects-blank-id', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );

    expect(
      notifier.replaceCandidates(revision: 1, presets: [_preset(' ', '无效')]),
      isFalse,
    );
    expect(container.read(mioControllerPresetCandidatesProvider).revision, 0);
  });

  test('controller.mio-candidates.replace.rejects-blank-name', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );

    expect(
      notifier.replaceCandidates(
        revision: 1,
        presets: [_preset('official.invalid', '')],
      ),
      isFalse,
    );
    expect(container.read(mioControllerPresetCandidatesProvider).revision, 0);
  });

  test('controller.mio-candidates.replace.accepts-empty-snapshot', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );

    expect(notifier.replaceCandidates(revision: 1, presets: const []), isTrue);
    final snapshot = container.read(mioControllerPresetCandidatesProvider);
    expect(snapshot.revision, 1);
    expect(snapshot.presets, isEmpty);
  });

  test('controller.mio-candidates.reset.restores-safe-presets', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );
    notifier.replaceCandidates(
      revision: 1,
      presets: [_preset('official.vibration.pulse', '脉冲吮吸')],
    );

    expect(notifier.resetToSafeDefaults(revision: 2), isTrue);
    final snapshot = container.read(mioControllerPresetCandidatesProvider);
    expect(snapshot.revision, 2);
    expect(snapshot.presets, hasLength(2));
  });

  test('controller.mio-candidates.reset.rejects-stale-revision', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );
    notifier.replaceCandidates(revision: 2, presets: const []);

    expect(notifier.resetToSafeDefaults(revision: 2), isFalse);
    expect(
      container.read(mioControllerPresetCandidatesProvider).presets,
      isEmpty,
    );
  });
}

ResolvedFavoriteSlotPreset _preset(String key, String name) {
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
      index: 0,
      waveformId: waveform.id,
    ),
    waveform: waveform,
  );
}
