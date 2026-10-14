import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_normalizer.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_validator.dart';

void main() {
  const validator = FavoriteSlotValidator();

  group('controller.favorite-slot-validation', () {
    test('accepts-valid-slots-and-returns-immutable-snapshots', () {
      final slots = [_slot(waveformId: 1), _slot(waveformId: 2, index: 1)];
      final eligibleWaveforms = _eligible(1, 2);
      final request = _request(
        candidateSlots: slots,
        eligibleWaveforms: eligibleWaveforms,
      );
      slots.clear();
      eligibleWaveforms.clear();
      final result = validator.validate(request);

      expect(result.validSlots, [
        _slot(waveformId: 1),
        _slot(waveformId: 2, index: 1),
      ]);
      expect(result.invalidCandidates, isEmpty);
      expect(() => request.candidateSlots.clear(), throwsUnsupportedError);
      expect(() => request.eligibleWaveforms.clear(), throwsUnsupportedError);
      expect(() => result.validSlots.clear(), throwsUnsupportedError);
      expect(() => result.invalidCandidates.clear(), throwsUnsupportedError);
    });

    test('rejects-out-of-range-position-with-every-applicable-reason', () {
      final result = validator.validate(
        _request(
          candidateSlots: [_slot(waveformId: 1, page: -1, index: 4)],
          eligibleWaveforms: _eligible(1),
        ),
      );

      expect(result.validSlots, isEmpty);
      expect(result.invalidCandidates, hasLength(1));
      expect(result.invalidCandidates.single.reasons, {
        FavoriteSlotValidationReason.pageOutOfRange,
        FavoriteSlotValidationReason.indexOutOfRange,
      });
      expect(
        () => result.invalidCandidates.single.reasons.clear(),
        throwsUnsupportedError,
      );
    });

    test('rejects-missing-and-cross-channel-waveform-references', () {
      final result = validator.validate(
        _request(
          candidateSlots: [
            _slot(waveformId: 99),
            _slot(waveformId: 2, index: 1),
          ],
          eligibleWaveforms: [_eligibleWaveform(2, WaveformChannel.vibration)],
        ),
      );

      expect(result.invalidCandidates.map((candidate) => candidate.reasons), [
        {FavoriteSlotValidationReason.waveformMissing},
        {FavoriteSlotValidationReason.waveformChannelMismatch},
      ]);
    });

    test('marks-every-slot-in-duplicate-position-and-waveform-groups', () {
      final result = validator.validate(
        _request(
          candidateSlots: [
            _slot(waveformId: 1),
            _slot(waveformId: 2),
            _slot(waveformId: 1, index: 1),
          ],
          eligibleWaveforms: _eligible(1, 2),
        ),
      );

      expect(result.validSlots, isEmpty);
      expect(result.invalidCandidates.map((candidate) => candidate.reasons), [
        {
          FavoriteSlotValidationReason.duplicatePosition,
          FavoriteSlotValidationReason.duplicateWaveform,
        },
        {FavoriteSlotValidationReason.duplicatePosition},
        {FavoriteSlotValidationReason.duplicateWaveform},
      ]);
    });

    test('accepts-empty-snapshot', () {
      final result = validator.validate(_request());

      expect(result.validSlots, isEmpty);
      expect(result.invalidCandidates, isEmpty);
      expect(
        () => result.validSlots.add(_slot(waveformId: 1)),
        throwsUnsupportedError,
      );
      expect(
        () => result.invalidCandidates.add(
          FavoriteSlotInvalidCandidate(
            slot: _slot(waveformId: 1),
            reasons: const [],
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('accepts-layout-upper-boundaries', () {
      final result = validator.validate(
        _request(
          candidateSlots: [_slot(waveformId: 1, page: 2, index: 3)],
          eligibleWaveforms: _eligible(1),
        ),
      );

      expect(result.validSlots, [_slot(waveformId: 1, page: 2, index: 3)]);
      expect(result.invalidCandidates, isEmpty);
    });

    test('rejects-each-layout-boundary-direction', () {
      final cases = [
        (
          _slot(waveformId: 1, page: -1),
          FavoriteSlotValidationReason.pageOutOfRange,
        ),
        (
          _slot(waveformId: 1, page: 3),
          FavoriteSlotValidationReason.pageOutOfRange,
        ),
        (
          _slot(waveformId: 1, index: -1),
          FavoriteSlotValidationReason.indexOutOfRange,
        ),
        (
          _slot(waveformId: 1, index: 4),
          FavoriteSlotValidationReason.indexOutOfRange,
        ),
      ];
      for (final (slot, expectedReason) in cases) {
        final result = validator.validate(
          _request(candidateSlots: [slot], eligibleWaveforms: _eligible(1)),
        );

        expect(result.invalidCandidates.single.reasons, {expectedReason});
      }
    });

    test('permits-position-reuse-across-channels', () {
      final result = validator.validate(
        _request(
          candidateSlots: [
            _slot(waveformId: 1),
            _slot(channel: WaveformChannel.vibration, waveformId: 2),
          ],
          eligibleWaveforms: [
            _eligibleWaveform(1, WaveformChannel.swing),
            _eligibleWaveform(2, WaveformChannel.vibration),
          ],
        ),
      );

      expect(result.validSlots, hasLength(2));
      expect(result.invalidCandidates, isEmpty);
    });

    test('retains-unaffected-valid-slots-in-input-order', () {
      final result = validator.validate(
        _request(
          candidateSlots: [
            _slot(waveformId: 1),
            _slot(waveformId: 99, index: 1),
            _slot(waveformId: 2, index: 2),
            _slot(waveformId: 3, index: 3),
            _slot(waveformId: 4, index: 3),
            _slot(waveformId: 5, page: 1),
          ],
          eligibleWaveforms: [
            _eligibleWaveform(1, WaveformChannel.swing),
            _eligibleWaveform(2, WaveformChannel.vibration),
            _eligibleWaveform(3, WaveformChannel.swing),
            _eligibleWaveform(4, WaveformChannel.swing),
            _eligibleWaveform(5, WaveformChannel.swing),
          ],
        ),
      );

      expect(result.validSlots, [
        _slot(waveformId: 1),
        _slot(waveformId: 5, page: 1),
      ]);
      expect(
        result.invalidCandidates.map((candidate) => candidate.slot.waveformId),
        [99, 2, 3, 4],
      );
    });

    test('reports-all-independent-reasons-for-one-slot', () {
      final result = validator.validate(
        _request(
          candidateSlots: [
            _slot(waveformId: 99, page: -1, index: 4),
            _slot(waveformId: 99, page: -1, index: 4),
          ],
        ),
      );

      expect(result.invalidCandidates.first.reasons, {
        FavoriteSlotValidationReason.pageOutOfRange,
        FavoriteSlotValidationReason.indexOutOfRange,
        FavoriteSlotValidationReason.waveformMissing,
        FavoriteSlotValidationReason.duplicatePosition,
        FavoriteSlotValidationReason.duplicateWaveform,
      });
    });

    test('flags-cross-channel-duplicate-waveform-globally', () {
      final result = validator.validate(
        _request(
          candidateSlots: [
            _slot(waveformId: 1),
            _slot(channel: WaveformChannel.vibration, waveformId: 1, index: 1),
          ],
          eligibleWaveforms: _eligible(1),
        ),
      );

      expect(result.invalidCandidates.map((candidate) => candidate.reasons), [
        {FavoriteSlotValidationReason.duplicateWaveform},
        {
          FavoriteSlotValidationReason.waveformChannelMismatch,
          FavoriteSlotValidationReason.duplicateWaveform,
        },
      ]);
    });

    test('rejects-invalid-request-configuration-and-duplicate-index-ids', () {
      expect(() => _request(pageCount: 0), throwsArgumentError);
      expect(() => _request(slotsPerPage: 0), throwsArgumentError);
      expect(
        () => _request(eligibleWaveforms: _eligible(1, 1)),
        throwsArgumentError,
      );
    });

    test('validates-the-final-normalized-plan-without-rewriting-it', () {
      final plan = FavoriteSlotPlan(
        channel: WaveformChannel.swing,
        slots: [_slot(waveformId: 1)],
        outcome: FavoriteSlotPlanOutcome.applied,
      );

      final result = validator.validatePlan(
        FavoriteSlotPlanValidationRequest(
          plan: plan,
          eligibleWaveforms: _eligible(1),
          pageCount: 3,
          slotsPerPage: 4,
        ),
      );

      expect(result.isValid, isTrue);
      expect(result.plan, same(plan));
      expect(result.violations, isEmpty);
    });
  });
}

FavoriteSlotValidationRequest _request({
  Iterable<FavoriteSlot> candidateSlots = const [],
  Iterable<FavoriteSlotEligibleWaveform> eligibleWaveforms = const [],
  int pageCount = 3,
  int slotsPerPage = 4,
}) => FavoriteSlotValidationRequest(
  candidateSlots: candidateSlots,
  eligibleWaveforms: eligibleWaveforms,
  pageCount: pageCount,
  slotsPerPage: slotsPerPage,
);

FavoriteSlot _slot({
  WaveformChannel channel = WaveformChannel.swing,
  int page = 0,
  int index = 0,
  required int waveformId,
}) => FavoriteSlot(
  channel: channel,
  page: page,
  index: index,
  waveformId: waveformId,
);

List<FavoriteSlotEligibleWaveform> _eligible(int first, [int? second]) => [
  _eligibleWaveform(first, WaveformChannel.swing),
  if (second != null) _eligibleWaveform(second, WaveformChannel.swing),
];

FavoriteSlotEligibleWaveform _eligibleWaveform(
  int id,
  WaveformChannel channel,
) => FavoriteSlotEligibleWaveform(
  id: id,
  waveformKey: 'waveform.$id',
  channel: channel,
);
