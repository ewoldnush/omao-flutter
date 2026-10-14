import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/custom_waveform_integrity_planner.dart';

void main() {
  const planner = CustomWaveformIntegrityPlanner();

  group('controller.custom-waveform-integrity', () {
    test('deletes content-invalid custom rows and invalidates their slots', () {
      final invalid = _custom(id: 1, key: 'custom:invalid').copyWith(name: ' ');

      final plan = planner.plan(
        CustomWaveformIntegrityPlanningRequest(
          localCustomWaveforms: [invalid],
          finalOfficialWaveforms: const [],
          favoriteSlots: [_slot(1)],
        ),
      );

      expect(plan.deleteWaveformIds, {1});
      expect(plan.invalidateFavoriteSlotByWaveformId, {1});
      expect(plan.remapFavoriteSlotCandidates, isEmpty);
    });

    test('keeps one custom duplicate and emits a same-channel slot remap', () {
      final older = _custom(
        id: 2,
        key: 'custom:duplicate',
        updatedAt: DateTime(2024),
      );
      final newer = _custom(
        id: 3,
        key: 'custom:duplicate',
        updatedAt: DateTime(2025),
      );

      final plan = planner.plan(
        CustomWaveformIntegrityPlanningRequest(
          localCustomWaveforms: [older, newer],
          finalOfficialWaveforms: const [],
          favoriteSlots: [_slot(2)],
        ),
      );

      expect(plan.deleteWaveformIds, {2});
      expect(plan.invalidateFavoriteSlotByWaveformId, {2});
      expect(plan.remapFavoriteSlotCandidates.single.sourceWaveformId, 2);
      expect(
        plan.remapFavoriteSlotCandidates.single.targetWaveformKey,
        'custom:duplicate',
      );
    });

    test('lets the final official row win a custom display-name conflict', () {
      final custom = _custom(id: 4, key: 'custom:same').copyWith(name: 'same');
      final official = _official(id: 99, key: 'official:same', name: 'same');

      final plan = planner.plan(
        CustomWaveformIntegrityPlanningRequest(
          localCustomWaveforms: [custom],
          finalOfficialWaveforms: [official],
          favoriteSlots: [_slot(4)],
        ),
      );

      expect(plan.deleteWaveformIds, {4});
      expect(
        plan.remapFavoriteSlotCandidates.single.targetWaveformKey,
        'official:same',
      );
    });
  });
}

Waveform _custom({required int id, required String key, DateTime? updatedAt}) =>
    Waveform(
      id: id,
      waveformKey: key,
      name: key,
      channel: WaveformChannel.swing,
      kind: WaveformKind.custom,
      isBuiltIn: false,
      updatedAt: updatedAt,
      keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
    );

Waveform _official({
  required int id,
  required String key,
  required String name,
}) => Waveform(
  id: id,
  waveformKey: key,
  officialKey: key,
  name: name,
  channel: WaveformChannel.swing,
  contentRevision: 1,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
);

FavoriteSlot _slot(int waveformId) => FavoriteSlot(
  channel: WaveformChannel.swing,
  page: 0,
  index: 0,
  waveformId: waveformId,
);
