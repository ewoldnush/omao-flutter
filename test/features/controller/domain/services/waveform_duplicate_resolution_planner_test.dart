import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/waveform_duplicate_resolution_planner.dart';
import 'package:omao_app/features/controller/domain/services/waveform_duplicate_survivor_selector.dart';

void main() {
  const selector = WaveformDuplicateSurvivorSelector();
  const planner = WaveformDuplicateResolutionPlanner();

  WaveformDuplicateSurvivorSelection selectionFor(
    Waveform survivor,
    Iterable<Waveform> discarded, {
    WaveformDuplicateCandidatePriority priority =
        WaveformDuplicateCandidatePriority.preferred,
  }) => selector.select(
    WaveformDuplicateSurvivorSelectionRequest(
      conflictKind: WaveformDuplicateConflictKind.waveformKey,
      channel: survivor.channel,
      candidates: [
        WaveformDuplicateCandidate(waveform: survivor, priority: priority),
        ...discarded.map(
          (waveform) => WaveformDuplicateCandidate(waveform: waveform),
        ),
      ],
    ),
  );

  group('controller.waveform-duplicate-resolution', () {
    test(
      'plans-a-same-channel-remap-and-invalidates-the-source-references',
      () {
        final survivor = _waveform(id: 1, key: 'custom:survivor');
        final discarded = _waveform(id: 2, key: 'custom:discarded');
        final plan = planner.plan(
          WaveformDuplicateResolutionRequest(
            selection: selectionFor(survivor, [
              discarded,
            ], priority: WaveformDuplicateCandidatePriority.preferred),
            survivor: survivor,
            discarded: [discarded],
            favoriteSlots: [_slot(2, WaveformChannel.swing)],
          ),
        );

        expect(plan.deleteWaveformIds, {2});
        expect(plan.invalidateFavoriteSlotByWaveformId, {2});
        expect(plan.remapCandidates, hasLength(1));
        expect(plan.remapCandidates.single.sourceWaveformId, 2);
        expect(
          plan.remapCandidates.single.targetWaveformKey,
          'custom:survivor',
        );
        expect(plan.remapCandidates.single.channel, WaveformChannel.swing);
      },
    );

    test('never-remaps-a-cross-channel-discarded-waveform', () {
      final survivor = _waveform(id: 1, key: 'custom:swing');
      final discarded = _waveform(
        id: 2,
        key: 'custom:vibration',
        channel: WaveformChannel.vibration,
      );
      final selection = WaveformDuplicateSurvivorSelection(
        survivorId: 1,
        survivorWaveformKey: 'custom:swing',
        discardedIds: {2},
        reason: WaveformDuplicateSurvivorReason.latestUpdatedAtThenLargestId,
      );
      final plan = planner.plan(
        WaveformDuplicateResolutionRequest(
          selection: selection,
          survivor: survivor,
          discarded: [discarded],
          favoriteSlots: [_slot(2, WaveformChannel.vibration)],
        ),
      );

      expect(plan.deleteWaveformIds, {2});
      expect(plan.invalidateFavoriteSlotByWaveformId, {2});
      expect(plan.remapCandidates, isEmpty);
    });

    test(
      'does-not-produce-slot-work-for-an-unreferenced-discarded-waveform',
      () {
        final survivor = _waveform(id: 1, key: 'custom:survivor');
        final discarded = _waveform(id: 2, key: 'custom:discarded');
        final plan = planner.plan(
          WaveformDuplicateResolutionRequest(
            selection: selectionFor(survivor, [discarded]),
            survivor: survivor,
            discarded: [discarded],
            favoriteSlots: const [],
          ),
        );

        expect(plan.deleteWaveformIds, {2});
        expect(plan.invalidateFavoriteSlotByWaveformId, isEmpty);
        expect(plan.remapCandidates, isEmpty);
      },
    );

    test('supports-an-unpersisted-authority-survivor-by-stable-key', () {
      final survivor = _waveform(id: -1, key: 'official.swing.1');
      final discarded = _waveform(id: 2, key: 'custom:discarded');
      final plan = planner.plan(
        WaveformDuplicateResolutionRequest(
          selection: selectionFor(
            survivor,
            [discarded],
            priority:
                WaveformDuplicateCandidatePriority.authorityConfirmedOfficial,
          ),
          survivor: survivor,
          discarded: [discarded],
          favoriteSlots: [_slot(2, WaveformChannel.swing)],
        ),
      );

      expect(plan.remapCandidates.single.targetWaveformKey, 'official.swing.1');
    });

    test('produces-one-remap-per-discarded-waveform-not-per-slot', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final discarded = _waveform(id: 2, key: 'custom:discarded');
      final plan = planner.plan(
        WaveformDuplicateResolutionRequest(
          selection: selectionFor(survivor, [discarded]),
          survivor: survivor,
          discarded: [discarded],
          favoriteSlots: [
            _slot(2, WaveformChannel.swing, page: 0, index: 0),
            _slot(2, WaveformChannel.swing, page: 1, index: 0),
          ],
        ),
      );

      expect(plan.remapCandidates, hasLength(1));
    });

    test('plans-multiple-discarded-waveforms-independently-by-channel', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final sameChannel = _waveform(id: 2, key: 'custom:same-channel');
      final crossChannel = _waveform(
        id: 3,
        key: 'custom:cross-channel',
        channel: WaveformChannel.vibration,
      );
      final unreferenced = _waveform(id: 4, key: 'custom:unreferenced');
      final selection = WaveformDuplicateSurvivorSelection(
        survivorId: 1,
        survivorWaveformKey: 'custom:survivor',
        discardedIds: {2, 3, 4},
        reason: WaveformDuplicateSurvivorReason.preferred,
      );
      final plan = planner.plan(
        WaveformDuplicateResolutionRequest(
          selection: selection,
          survivor: survivor,
          discarded: [sameChannel, crossChannel, unreferenced],
          favoriteSlots: [
            _slot(2, WaveformChannel.swing),
            _slot(3, WaveformChannel.vibration),
          ],
        ),
      );

      expect(plan.deleteWaveformIds, {2, 3, 4});
      expect(plan.invalidateFavoriteSlotByWaveformId, {2, 3});
      expect(
        plan.remapCandidates.map((candidate) => candidate.sourceWaveformId),
        [2],
      );
    });

    test('ignores-slots-that-reference-non-discarded-waveforms', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final discarded = _waveform(id: 2, key: 'custom:discarded');
      final plan = planner.plan(
        WaveformDuplicateResolutionRequest(
          selection: selectionFor(survivor, [discarded]),
          survivor: survivor,
          discarded: [discarded],
          favoriteSlots: [_slot(99, WaveformChannel.swing)],
        ),
      );

      expect(plan.deleteWaveformIds, {2});
      expect(plan.invalidateFavoriteSlotByWaveformId, isEmpty);
      expect(plan.remapCandidates, isEmpty);
    });

    test('accepts-a-noop-selection-without-discarded-rows', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final plan = planner.plan(
        WaveformDuplicateResolutionRequest(
          selection: WaveformDuplicateSurvivorSelection(
            survivorId: 1,
            survivorWaveformKey: 'custom:survivor',
            discardedIds: const {},
            reason:
                WaveformDuplicateSurvivorReason.latestUpdatedAtThenLargestId,
          ),
          survivor: survivor,
          discarded: const [],
          favoriteSlots: [_slot(1, WaveformChannel.swing)],
        ),
      );

      expect(plan.deleteWaveformIds, isEmpty);
      expect(plan.invalidateFavoriteSlotByWaveformId, isEmpty);
      expect(plan.remapCandidates, isEmpty);
    });

    test(
      'keeps-a-same-channel-remap-candidate-for-a-malformed-cross-channel-slot',
      () {
        final survivor = _waveform(id: 1, key: 'custom:survivor');
        final discarded = _waveform(id: 2, key: 'custom:discarded');
        final plan = planner.plan(
          WaveformDuplicateResolutionRequest(
            selection: selectionFor(survivor, [discarded]),
            survivor: survivor,
            discarded: [discarded],
            favoriteSlots: [_slot(2, WaveformChannel.vibration)],
          ),
        );

        expect(plan.invalidateFavoriteSlotByWaveformId, {2});
        expect(plan.remapCandidates, hasLength(1));
        expect(plan.remapCandidates.single.channel, WaveformChannel.swing);
      },
    );

    test('rejects-a-selection-that-does-not-match-the-supplied-rows', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final discarded = _waveform(id: 2, key: 'custom:discarded');
      final selection = WaveformDuplicateSurvivorSelection(
        survivorId: 1,
        survivorWaveformKey: 'custom:other',
        discardedIds: {2},
        reason: WaveformDuplicateSurvivorReason.latestUpdatedAtThenLargestId,
      );

      expect(
        () => WaveformDuplicateResolutionRequest(
          selection: selection,
          survivor: survivor,
          discarded: [discarded],
          favoriteSlots: const [],
        ),
        throwsArgumentError,
      );
    });

    test('rejects-an-inconsistent-virtual-or-blank-survivor-target', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final discarded = _waveform(id: 2, key: 'custom:discarded');
      final virtualSelection = WaveformDuplicateSurvivorSelection(
        survivorId: null,
        survivorWaveformKey: 'custom:survivor',
        discardedIds: {2},
        reason: WaveformDuplicateSurvivorReason.authorityConfirmedOfficial,
      );
      final blankKeySelection = WaveformDuplicateSurvivorSelection(
        survivorId: 1,
        survivorWaveformKey: '',
        discardedIds: {2},
        reason: WaveformDuplicateSurvivorReason.preferred,
      );

      expect(
        () => WaveformDuplicateResolutionRequest(
          selection: virtualSelection,
          survivor: survivor,
          discarded: [discarded],
          favoriteSlots: const [],
        ),
        throwsArgumentError,
      );
      expect(
        () => WaveformDuplicateResolutionRequest(
          selection: blankKeySelection,
          survivor: survivor.copyWith(waveformKey: ''),
          discarded: [discarded],
          favoriteSlots: const [],
        ),
        throwsArgumentError,
      );
    });

    test('rejects-a-selection-with-a-mismatched-persisted-survivor-id', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final discarded = _waveform(id: 2, key: 'custom:discarded');
      final selection = WaveformDuplicateSurvivorSelection(
        survivorId: 99,
        survivorWaveformKey: 'custom:survivor',
        discardedIds: {2},
        reason: WaveformDuplicateSurvivorReason.preferred,
      );

      expect(
        () => WaveformDuplicateResolutionRequest(
          selection: selection,
          survivor: survivor,
          discarded: [discarded],
          favoriteSlots: const [],
        ),
        throwsArgumentError,
      );
    });

    test('rejects-missing-duplicate-or-survivor-discarded-rows', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final discarded = _waveform(id: 2, key: 'custom:discarded');
      final selection = selectionFor(survivor, [discarded]);

      expect(
        () => WaveformDuplicateResolutionRequest(
          selection: selection,
          survivor: survivor,
          discarded: const [],
          favoriteSlots: const [],
        ),
        throwsArgumentError,
      );
      expect(
        () => WaveformDuplicateResolutionRequest(
          selection: selection,
          survivor: survivor,
          discarded: [discarded, discarded],
          favoriteSlots: const [],
        ),
        throwsArgumentError,
      );
      expect(
        () => WaveformDuplicateResolutionRequest(
          selection: selection,
          survivor: survivor,
          discarded: [survivor],
          favoriteSlots: const [],
        ),
        throwsArgumentError,
      );
    });

    test('rejects-an-unpersisted-discarded-waveform', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final discarded = _waveform(id: -1, key: 'custom:draft');
      final selection = WaveformDuplicateSurvivorSelection(
        survivorId: 1,
        survivorWaveformKey: 'custom:survivor',
        discardedIds: {-1},
        reason: WaveformDuplicateSurvivorReason.preferred,
      );

      expect(
        () => WaveformDuplicateResolutionRequest(
          selection: selection,
          survivor: survivor,
          discarded: [discarded],
          favoriteSlots: const [],
        ),
        throwsArgumentError,
      );
    });

    test('snapshots-input-and-returns-immutable-collections', () {
      final survivor = _waveform(id: 1, key: 'custom:survivor');
      final discarded = _waveform(id: 2, key: 'custom:discarded');
      final slots = [_slot(2, WaveformChannel.swing)];
      final request = WaveformDuplicateResolutionRequest(
        selection: selectionFor(survivor, [discarded]),
        survivor: survivor,
        discarded: [discarded],
        favoriteSlots: slots,
      );
      slots.clear();

      final plan = planner.plan(request);
      expect(plan.remapCandidates, hasLength(1));
      expect(() => plan.deleteWaveformIds.add(4), throwsUnsupportedError);
      expect(() => plan.remapCandidates.clear(), throwsUnsupportedError);
      expect(
        () => plan.invalidateFavoriteSlotByWaveformId.add(4),
        throwsUnsupportedError,
      );
    });
  });
}

Waveform _waveform({
  required int id,
  required String key,
  WaveformChannel channel = WaveformChannel.swing,
}) => Waveform(
  id: id,
  waveformKey: key,
  name: key,
  channel: channel,
  kind: WaveformKind.custom,
  isBuiltIn: false,
);

FavoriteSlot _slot(
  int waveformId,
  WaveformChannel channel, {
  int page = 0,
  int index = 0,
}) => FavoriteSlot(
  channel: channel,
  page: page,
  index: index,
  waveformId: waveformId,
);
