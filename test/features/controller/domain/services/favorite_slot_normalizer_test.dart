import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_normalizer.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_remap_candidate.dart';

void main() {
  const normalizer = FavoriteSlotNormalizer();

  group('controller.favorite-slot.plan', () {
    test('configuration-requires-positive-page-and-slot-counts', () {
      expect(
        () => FavoriteSlotNormalizer(pageCount: 0),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => FavoriteSlotNormalizer(slotsPerPage: 0),
        throwsA(isA<AssertionError>()),
      );
    });

    test('uses-configured-page-and-slot-bounds', () {
      const constrained = FavoriteSlotNormalizer(pageCount: 1, slotsPerPage: 1);
      final reconciled = constrained.plan(
        _reconciliation([_slot(1), _slot(2, page: 1)]),
      );
      final add = constrained.plan(
        _edit(
          currentSlots: [_slot(1)],
          change: const FavoriteSlotAddToPage(waveformId: 2, page: 0),
        ),
      );

      expect(reconciled.slots, [_slot(1)]);
      expect(
        reconciled.discardedCandidates.single.reason,
        FavoriteSlotDiscardReason.pageOutOfRange,
      );
      expect(add.outcome, FavoriteSlotPlanOutcome.editRejected);
      expect(add.editRejection, FavoriteSlotEditRejection.pageFull);
    });

    test('reconciliation-compacts-valid-slots', () {
      final plan = normalizer.plan(
        _reconciliation([
          _slot(3, page: 1, index: 3),
          _slot(2, index: 3),
          _slot(1, index: 2),
        ]),
      );

      expect(plan.slots, [_slot(1), _slot(2, index: 1), _slot(3, page: 1)]);
    });

    test(
      'reconciliation-resolves-same-position-conflicts-deterministically',
      () {
        final plan = normalizer.plan(_reconciliation([_slot(2), _slot(1)]));

        expect(plan.slots, [_slot(1), _slot(2, index: 1)]);
      },
    );

    test(
      'reconciliation-drops-invalid-cross-channel-and-duplicate-references',
      () {
        final plan = normalizer.plan(
          _reconciliation(
            [
              _slot(1, channel: WaveformChannel.vibration),
              _slot(1, page: -1),
              _slot(1, index: -1),
              _slot(3, index: 4),
              _slot(4, index: 2),
              _slot(3, page: 3),
              _slot(99, index: 1),
              _slot(1, page: 1),
              _slot(1, page: 2, index: 2),
              _slot(2, page: 2, index: 3),
            ],
            eligibleWaveformIds: const {1, 2, 3},
          ),
        );

        expect(plan.slots, [_slot(1, page: 1), _slot(2, page: 2)]);
      },
    );

    test('edit-adds-an-eligible-waveform-to-the-requested-page', () {
      final plan = normalizer.plan(
        _edit(
          currentSlots: [_slot(1)],
          change: const FavoriteSlotAddToPage(waveformId: 2, page: 1),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.applied);
      expect(plan.slots, [_slot(1), _slot(2, page: 1)]);
    });

    test('edit-rejects-invalid-additions', () {
      final cases = <(FavoriteSlotEditChange, FavoriteSlotEditRejection)>[
        (
          const FavoriteSlotAddToPage(waveformId: 2, page: 3),
          FavoriteSlotEditRejection.invalidPage,
        ),
        (
          const FavoriteSlotAddToPage(waveformId: 99, page: 0),
          FavoriteSlotEditRejection.waveformUnavailable,
        ),
        (
          const FavoriteSlotAddToPage(waveformId: 1, page: 0),
          FavoriteSlotEditRejection.waveformAlreadyConfigured,
        ),
      ];
      for (final testCase in cases) {
        final plan = normalizer.plan(
          _edit(currentSlots: [_slot(1)], change: testCase.$1),
        );
        expect(plan.outcome, FavoriteSlotPlanOutcome.editRejected);
        expect(plan.editRejection, testCase.$2);
        expect(plan.slots, [_slot(1)]);
      }
    });

    test('edit-rejects-adding-to-a-full-page', () {
      final plan = normalizer.plan(
        _edit(
          currentSlots: [
            _slot(1),
            _slot(2, index: 1),
            _slot(3, index: 2),
            _slot(4, index: 3),
          ],
          eligibleWaveformIds: const {1, 2, 3, 4, 5},
          change: const FavoriteSlotAddToPage(waveformId: 5, page: 0),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.editRejected);
      expect(plan.editRejection, FavoriteSlotEditRejection.pageFull);
    });

    test('edit-rejects-removing-the-last-valid-slot', () {
      final plan = normalizer.plan(
        _edit(
          currentSlots: [_slot(1, page: 1, index: 2)],
          change: const FavoriteSlotRemoveAt(page: 1, index: 0),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.lastSlotRemovalRejected);
      expect(plan.slots, [_slot(1, page: 1)]);
    });

    test('edit-removes-and-compacts-when-another-slot-remains', () {
      final plan = normalizer.plan(
        _edit(
          currentSlots: [_slot(1), _slot(2, index: 1)],
          change: const FavoriteSlotRemoveAt(page: 0, index: 0),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.applied);
      expect(plan.slots, [_slot(2)]);
    });

    test('edit-replaces-an-existing-slot', () {
      final plan = normalizer.plan(
        _edit(
          currentSlots: [_slot(1), _slot(2, index: 1)],
          eligibleWaveformIds: const {1, 2, 3},
          change: const FavoriteSlotReplaceAt(page: 0, index: 1, waveformId: 3),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.applied);
      expect(plan.slots, [_slot(1), _slot(3, index: 1)]);
    });

    test('edit-replacing-with-the-current-waveform-is-idempotent', () {
      final plan = normalizer.plan(
        _edit(
          currentSlots: [_slot(1)],
          change: const FavoriteSlotReplaceAt(page: 0, index: 0, waveformId: 1),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.applied);
      expect(plan.slots, [_slot(1)]);
    });

    test('edit-rejects-invalid-replacement-target-or-waveform', () {
      final cases = <(FavoriteSlotEditChange, FavoriteSlotEditRejection)>[
        (
          const FavoriteSlotReplaceAt(page: 0, index: 2, waveformId: 3),
          FavoriteSlotEditRejection.slotNotFound,
        ),
        (
          const FavoriteSlotReplaceAt(page: 0, index: 0, waveformId: 99),
          FavoriteSlotEditRejection.waveformUnavailable,
        ),
        (
          const FavoriteSlotReplaceAt(page: 0, index: 0, waveformId: 2),
          FavoriteSlotEditRejection.waveformAlreadyConfigured,
        ),
      ];
      for (final testCase in cases) {
        final plan = normalizer.plan(
          _edit(
            currentSlots: [_slot(1), _slot(2, index: 1)],
            eligibleWaveformIds: const {1, 2, 3},
            change: testCase.$1,
          ),
        );
        expect(plan.outcome, FavoriteSlotPlanOutcome.editRejected);
        expect(plan.editRejection, testCase.$2);
      }
    });

    test('edit-add-repairs-an-empty-draft-with-the-user-selected-waveform', () {
      final plan = normalizer.plan(
        _edit(
          currentSlots: [_slot(99)],
          change: const FavoriteSlotAddToPage(waveformId: 1, page: 2),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.applied);
      expect(plan.slots, [_slot(1, page: 2)]);
      expect(
        plan.discardedCandidates.single.reason,
        FavoriteSlotDiscardReason.waveformMissing,
      );
    });

    test('edit-does-not-repair-an-empty-draft-with-remove-or-replace', () {
      final remove = normalizer.plan(
        _edit(
          currentSlots: [_slot(99)],
          change: const FavoriteSlotRemoveAt(page: 0, index: 0),
        ),
      );
      final replace = normalizer.plan(
        _edit(
          currentSlots: [_slot(99)],
          change: const FavoriteSlotReplaceAt(page: 0, index: 0, waveformId: 1),
        ),
      );

      for (final plan in [remove, replace]) {
        expect(plan.outcome, FavoriteSlotPlanOutcome.minimumSlotUnresolved);
        expect(plan.slots, isEmpty);
      }
    });

    test('edit-does-not-repair-an-empty-draft-with-an-invalid-add', () {
      final invalidPage = normalizer.plan(
        _edit(
          currentSlots: [_slot(99)],
          change: const FavoriteSlotAddToPage(waveformId: 1, page: 3),
        ),
      );
      final unavailable = normalizer.plan(
        _edit(
          currentSlots: [_slot(99)],
          change: const FavoriteSlotAddToPage(waveformId: 99, page: 0),
        ),
      );

      expect(invalidPage.outcome, FavoriteSlotPlanOutcome.editRejected);
      expect(invalidPage.editRejection, FavoriteSlotEditRejection.invalidPage);
      expect(invalidPage.slots, isEmpty);
      expect(unavailable.outcome, FavoriteSlotPlanOutcome.editRejected);
      expect(
        unavailable.editRejection,
        FavoriteSlotEditRejection.waveformUnavailable,
      );
      expect(unavailable.slots, isEmpty);
    });

    test(
      'reconciliation-restores-authority-default-layout-for-an-empty-candidate',
      () {
        final plan = normalizer.plan(
          _reconciliation(
            const [],
            emptyResolution: FavoriteSlotRestoreAuthorityDefaults(const [
              2,
              3,
              4,
            ]),
          ),
        );

        expect(plan.outcome, FavoriteSlotPlanOutcome.applied);
        expect(plan.usedAuthorityDefaults, isTrue);
        expect(plan.slots, [_slot(2), _slot(3, index: 1), _slot(4, index: 2)]);
      },
    );

    test(
      'reconciliation-restores-authority-defaults-after-all-candidates-are-invalid',
      () {
        final plan = normalizer.plan(
          _reconciliation(
            [_slot(99)],
            emptyResolution: FavoriteSlotRestoreAuthorityDefaults(const [2, 3]),
          ),
        );

        expect(plan.outcome, FavoriteSlotPlanOutcome.applied);
        expect(plan.usedAuthorityDefaults, isTrue);
        expect(plan.slots, [_slot(2), _slot(3, index: 1)]);
      },
    );

    test(
      'reconciliation-does-not-use-authority-defaults-when-a-valid-candidate-remains',
      () {
        final plan = normalizer.plan(
          _reconciliation(
            [_slot(1, page: 2, index: 1)],
            emptyResolution: FavoriteSlotRestoreAuthorityDefaults(const [2, 3]),
          ),
        );

        expect(plan.usedAuthorityDefaults, isFalse);
        expect(plan.slots, [_slot(1, page: 2)]);
      },
    );

    test(
      'reconciliation-requires-minimum-slot-resolution-without-valid-authority-defaults',
      () {
        final missing = normalizer.plan(
          _reconciliation(
            const [],
            emptyResolution: FavoriteSlotRestoreAuthorityDefaults(const [99]),
          ),
        );
        final crossChannel = normalizer.plan(
          FavoriteSlotReconciliationRequest(
            channel: WaveformChannel.swing,
            eligibleWaveforms: [
              _eligibleWaveform(2, WaveformChannel.vibration),
            ],
            candidateSlots: const [],
            emptyResolution: FavoriteSlotRestoreAuthorityDefaults(const [2]),
          ),
        );
        final noAuthority = normalizer.plan(
          _reconciliation(
            const [],
            emptyResolution: const FavoriteSlotFailWhenEmpty(),
          ),
        );

        for (final plan in [missing, crossChannel, noAuthority]) {
          expect(plan.outcome, FavoriteSlotPlanOutcome.minimumSlotUnresolved);
          expect(plan.slots, isEmpty);
        }
      },
    );

    test('reconciliation-limits-authority-default-layout-to-twelve-slots', () {
      final plan = normalizer.plan(
        _reconciliation(
          const [],
          eligibleWaveformIds: {for (var id = 1; id <= 13; id++) id},
          emptyResolution: FavoriteSlotRestoreAuthorityDefaults([
            for (var id = 1; id <= 13; id++) id,
          ]),
        ),
      );

      expect(plan.slots, hasLength(12));
      expect(plan.slots.last, _slot(12, page: 2, index: 3));
    });

    test('request-snapshots-input-and-returns-an-immutable-plan', () {
      final candidates = [_slot(1, index: 2)];
      final eligible = [_eligibleWaveform(1, WaveformChannel.swing)];
      final request = _reconciliation(candidates, eligibleWaveforms: eligible);
      candidates.clear();
      eligible.clear();
      final plan = normalizer.plan(request);

      expect(plan.slots, [_slot(1)]);
      expect(request.eligibleWaveforms, hasLength(1));
      expect(
        () =>
            request.eligibleWaveforms[2] = _eligibleWaveform(
              2,
              WaveformChannel.swing,
            ),
        throwsUnsupportedError,
      );
      expect(() => plan.slots.add(_slot(2)), throwsUnsupportedError);
      expect(
        () => plan.discardedCandidates.add(
          FavoriteSlotDiscardedCandidate(
            slot: _slot(2),
            reason: FavoriteSlotDiscardReason.waveformMissing,
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('edit-rejects-a-known-waveform-from-another-channel', () {
      final plan = normalizer.plan(
        _edit(
          currentSlots: [_slot(1)],
          eligibleWaveforms: [
            _eligibleWaveform(1, WaveformChannel.swing),
            _eligibleWaveform(2, WaveformChannel.vibration),
          ],
          change: const FavoriteSlotAddToPage(waveformId: 2, page: 0),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.editRejected);
      expect(plan.editRejection, FavoriteSlotEditRejection.waveformUnavailable);
      expect(plan.slots, [_slot(1)]);
    });

    test('edit-rejection-retains-diagnostics-for-invalid-current-slots', () {
      final invalid = _slot(99, index: 1);
      final plan = normalizer.plan(
        _edit(
          currentSlots: [_slot(1), invalid],
          change: const FavoriteSlotAddToPage(waveformId: 2, page: 3),
        ),
      );

      expect(plan.outcome, FavoriteSlotPlanOutcome.editRejected);
      expect(plan.editRejection, FavoriteSlotEditRejection.invalidPage);
      expect(plan.discardedCandidates, hasLength(1));
      expect(plan.discardedCandidates.single.slot, invalid);
      expect(
        plan.discardedCandidates.single.reason,
        FavoriteSlotDiscardReason.waveformMissing,
      );
    });

    test(
      'reconciliation-rejects-an-otherwise-known-cross-channel-waveform',
      () {
        final plan = normalizer.plan(
          FavoriteSlotReconciliationRequest(
            channel: WaveformChannel.swing,
            eligibleWaveforms: [
              _eligibleWaveform(1, WaveformChannel.vibration),
            ],
            candidateSlots: [_slot(1)],
            emptyResolution: const FavoriteSlotFailWhenEmpty(),
          ),
        );

        expect(plan.outcome, FavoriteSlotPlanOutcome.minimumSlotUnresolved);
        expect(plan.discardedCandidates, hasLength(1));
        expect(
          plan.discardedCandidates.single.reason,
          FavoriteSlotDiscardReason.waveformChannelMismatch,
        );
      },
    );

    test('reconciliation-reports-each-discarded-candidate-reason', () {
      final plan = normalizer.plan(
        _reconciliation(
          [
            _slot(1, channel: WaveformChannel.vibration),
            _slot(1, page: -1),
            _slot(1, index: 4),
            _slot(99),
            _slot(3),
            _slot(2),
            _slot(2, page: 1),
          ],
          eligibleWaveforms: [
            _eligibleWaveform(1, WaveformChannel.swing),
            _eligibleWaveform(2, WaveformChannel.swing),
            _eligibleWaveform(3, WaveformChannel.vibration),
          ],
        ),
      );

      expect(plan.slots, [_slot(2)]);
      expect(
        plan.discardedCandidates.map((item) => item.reason),
        containsAll(<FavoriteSlotDiscardReason>[
          FavoriteSlotDiscardReason.slotChannelMismatch,
          FavoriteSlotDiscardReason.pageOutOfRange,
          FavoriteSlotDiscardReason.indexOutOfRange,
          FavoriteSlotDiscardReason.waveformMissing,
          FavoriteSlotDiscardReason.waveformChannelMismatch,
          FavoriteSlotDiscardReason.duplicateWaveform,
        ]),
      );
      expect(plan.discardedCandidates, hasLength(6));
    });

    test('request-rejects-duplicate-eligible-waveform-ids', () {
      expect(
        () => _reconciliation(
          const [],
          eligibleWaveforms: [
            _eligibleWaveform(1, WaveformChannel.swing),
            _eligibleWaveform(1, WaveformChannel.swing),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('plan-always-identifies-its-request-channel', () {
      final applied = normalizer.plan(
        FavoriteSlotReconciliationRequest(
          channel: WaveformChannel.vibration,
          eligibleWaveforms: [_eligibleWaveform(1, WaveformChannel.vibration)],
          candidateSlots: [_slot(1, channel: WaveformChannel.vibration)],
          emptyResolution: const FavoriteSlotFailWhenEmpty(),
        ),
      );
      final rejected = normalizer.plan(
        FavoriteSlotEditRequest(
          channel: WaveformChannel.vibration,
          eligibleWaveforms: [_eligibleWaveform(1, WaveformChannel.vibration)],
          currentSlots: [_slot(1, channel: WaveformChannel.vibration)],
          change: const FavoriteSlotAddToPage(waveformId: 1, page: 3),
        ),
      );
      final lastRemoval = normalizer.plan(
        FavoriteSlotEditRequest(
          channel: WaveformChannel.vibration,
          eligibleWaveforms: [_eligibleWaveform(1, WaveformChannel.vibration)],
          currentSlots: [_slot(1, channel: WaveformChannel.vibration)],
          change: const FavoriteSlotRemoveAt(page: 0, index: 0),
        ),
      );
      final unresolved = normalizer.plan(
        FavoriteSlotReconciliationRequest(
          channel: WaveformChannel.vibration,
          eligibleWaveforms: const [],
          candidateSlots: const [],
          emptyResolution: const FavoriteSlotFailWhenEmpty(),
        ),
      );

      for (final plan in [applied, rejected, lastRemoval, unresolved]) {
        expect(plan.channel, WaveformChannel.vibration);
      }
    });

    test(
      'reconciliation-applies-unified-waveform-slot-impacts-before-layout',
      () {
        final plan = normalizer.plan(
          _reconciliation(
            [_slot(1), _slot(2, index: 1), _slot(3, index: 2)],
            eligibleWaveforms: [
              _eligibleWaveform(2, WaveformChannel.swing),
              _eligibleWaveform(4, WaveformChannel.swing),
            ],
            invalidatedWaveformIds: const {1, 3},
            remapCandidates: const [
              FavoriteSlotRemapCandidate(
                sourceWaveformId: 1,
                targetWaveformKey: 'custom:4',
                channel: WaveformChannel.swing,
              ),
            ],
          ),
        );

        expect(plan.slots, [_slot(4), _slot(2, index: 1)]);
        expect(
          plan.discardedCandidates.single.reason,
          FavoriteSlotDiscardReason.waveformInvalidated,
        );
      },
    );
  });
}

FavoriteSlotEditRequest _edit({
  required Iterable<FavoriteSlot> currentSlots,
  required FavoriteSlotEditChange change,
  Set<int> eligibleWaveformIds = const {1, 2, 3, 4},
  Iterable<FavoriteSlotEligibleWaveform>? eligibleWaveforms,
}) => FavoriteSlotEditRequest(
  channel: WaveformChannel.swing,
  eligibleWaveforms: eligibleWaveforms ?? _eligible(eligibleWaveformIds),
  currentSlots: currentSlots,
  change: change,
);

FavoriteSlotReconciliationRequest _reconciliation(
  Iterable<FavoriteSlot> candidateSlots, {
  Set<int> eligibleWaveformIds = const {1, 2, 3, 4},
  Iterable<FavoriteSlotEligibleWaveform>? eligibleWaveforms,
  Iterable<int> invalidatedWaveformIds = const [],
  Iterable<FavoriteSlotRemapCandidate> remapCandidates = const [],
  FavoriteSlotEmptyResolution emptyResolution =
      const FavoriteSlotFailWhenEmpty(),
}) => FavoriteSlotReconciliationRequest(
  channel: WaveformChannel.swing,
  eligibleWaveforms: eligibleWaveforms ?? _eligible(eligibleWaveformIds),
  candidateSlots: candidateSlots,
  emptyResolution: emptyResolution,
  invalidatedWaveformIds: invalidatedWaveformIds,
  remapCandidates: remapCandidates,
);

FavoriteSlot _slot(
  int waveformId, {
  WaveformChannel channel = WaveformChannel.swing,
  int page = 0,
  int index = 0,
}) => FavoriteSlot(
  channel: channel,
  page: page,
  index: index,
  waveformId: waveformId,
);

List<FavoriteSlotEligibleWaveform> _eligible(Iterable<int> ids) => [
  for (final id in ids) _eligibleWaveform(id, WaveformChannel.swing),
];

FavoriteSlotEligibleWaveform _eligibleWaveform(
  int id,
  WaveformChannel channel,
) => FavoriteSlotEligibleWaveform(
  id: id,
  waveformKey: 'custom:$id',
  channel: channel,
);
