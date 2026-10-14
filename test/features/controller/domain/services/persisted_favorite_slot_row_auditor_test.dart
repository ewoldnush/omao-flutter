import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/persisted_favorite_slot_row_auditor.dart';

void main() {
  const auditor = PersistedFavoriteSlotRowAuditor();

  group('controller.persisted-favorite-slot-row-auditor', () {
    test('decodes-supported-channel-enums-and-preserves-slot-fields', () {
      final result = auditor.audit([
        _row(id: 1, channel: 'swing', page: 2, index: 3, waveformId: 41),
        _row(id: 2, channel: 'vibration', page: 0, index: 1, waveformId: 42),
      ]);

      expect(result.rejectedRows, isEmpty);
      expect(result.diagnostics, isEmpty);
      expect(result.decodedSlots, const [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 2,
          index: 3,
          waveformId: 41,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 1,
          waveformId: 42,
        ),
      ]);
    });

    test('rejects-an-unknown-channel-without-dropping-decodable-neighbors', () {
      final result = auditor.audit([
        _row(id: 3, channel: 'pulse'),
        _row(id: 4, channel: 'swing'),
      ]);

      expect(result.decodedSlots.map((slot) => slot.waveformId), [4]);
      expect(result.rejectedPersistedSlotIds, {3});
      expect(result.rejectedRows.single.issues, {
        PersistedFavoriteSlotRowAuditIssueKind.unknownChannel,
      });
    });

    test('collects-all-structural-decode-issues-for-one-row', () {
      final result = auditor.audit([_row(id: 0, channel: ' vibration ')]);

      expect(result.decodedSlots, isEmpty);
      expect(result.rejectedPersistedSlotIds, isEmpty);
      expect(result.rejectedRows.single.issues, {
        PersistedFavoriteSlotRowAuditIssueKind.invalidPersistedId,
        PersistedFavoriteSlotRowAuditIssueKind.unknownChannel,
      });
      expect(result.diagnostics, hasLength(2));
    });

    test('rejects-every-row-that-shares-a-persisted-id', () {
      final result = auditor.audit([
        _row(id: 5, page: 0),
        _row(id: 5, page: 1),
      ]);

      expect(result.decodedSlots, isEmpty);
      expect(result.rejectedPersistedSlotIds, {5});
      expect(result.rejectedRows, hasLength(2));
      expect(
        result.rejectedRows.every(
          (row) => row.issues.contains(
            PersistedFavoriteSlotRowAuditIssueKind.duplicatePersistedId,
          ),
        ),
        isTrue,
      );
    });

    test('leaves-layout-and-reference-repair-for-slot-components', () {
      final result = auditor.audit([
        _row(id: 6, page: -1, index: 99, waveformId: -3),
      ]);

      expect(result.rejectedRows, isEmpty);
      expect(result.decodedSlots, const [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: -1,
          index: 99,
          waveformId: -3,
        ),
      ]);
    });

    test('returns-immutable-result-collections', () {
      final result = auditor.audit([_row(id: 7)]);

      expect(
        () => result.decodedSlots.add(
          const FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 8,
          ),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => result.rejectedPersistedSlotIds.add(9),
        throwsUnsupportedError,
      );
    });

    test('empty-snapshot-returns-an-empty-immutable-result', () {
      final result = auditor.audit(const []);

      expect(result.decodedSlots, isEmpty);
      expect(result.rejectedRows, isEmpty);
      expect(result.rejectedPersistedSlotIds, isEmpty);
      expect(result.diagnostics, isEmpty);
      expect(
        () => result.decodedSlots.add(
          const FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 1,
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('returns-all-rejection-collections-immutable', () {
      final result = auditor.audit([_row(id: 8, channel: 'unknown')]);
      final rejection = result.rejectedRows.single;

      expect(() => result.rejectedRows.add(rejection), throwsUnsupportedError);
      expect(
        () => rejection.issues.add(
          PersistedFavoriteSlotRowAuditIssueKind.invalidPersistedId,
        ),
        throwsUnsupportedError,
      );
      expect(
        () => result.diagnostics.add(
          const PersistedFavoriteSlotRowAuditIssue(
            slotId: 8,
            kind: PersistedFavoriteSlotRowAuditIssueKind.unknownChannel,
          ),
        ),
        throwsUnsupportedError,
      );
    });
  });
}

PersistedFavoriteSlotRow _row({
  required int id,
  String channel = 'swing',
  int page = 0,
  int index = 0,
  int waveformId = 4,
}) => PersistedFavoriteSlotRow(
  id: id,
  channel: channel,
  page: page,
  index: index,
  waveformId: waveformId,
);
