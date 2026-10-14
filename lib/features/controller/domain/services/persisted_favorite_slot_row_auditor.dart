import '../models/favorite_slot.dart';
import '../models/waveform.dart';

/// Raw, already-read favorite-slot data before its channel string is converted
/// to a domain enum.
class PersistedFavoriteSlotRow {
  const PersistedFavoriteSlotRow({
    required this.id,
    required this.channel,
    required this.page,
    required this.index,
    required this.waveformId,
  });

  final int id;
  final String channel;
  final int page;
  final int index;
  final int waveformId;
}

enum PersistedFavoriteSlotRowAuditIssueKind {
  invalidPersistedId,
  duplicatePersistedId,
  unknownChannel,
}

class PersistedFavoriteSlotRowAuditIssue {
  const PersistedFavoriteSlotRowAuditIssue({
    required this.slotId,
    required this.kind,
  });

  final int slotId;
  final PersistedFavoriteSlotRowAuditIssueKind kind;
}

class PersistedFavoriteSlotRowRejection {
  PersistedFavoriteSlotRowRejection({
    required this.row,
    required Iterable<PersistedFavoriteSlotRowAuditIssueKind> issues,
  }) : issues = Set.unmodifiable(issues);

  final PersistedFavoriteSlotRow row;
  final Set<PersistedFavoriteSlotRowAuditIssueKind> issues;
}

/// Immutable safe-decode result for a batch of persisted favorite-slot rows.
///
/// Layout and reference validity deliberately remain with
/// [FavoriteSlotValidator] and [FavoriteSlotNormalizer].
class PersistedFavoriteSlotRowAuditResult {
  PersistedFavoriteSlotRowAuditResult({
    required Iterable<FavoriteSlot> decodedSlots,
    required Iterable<PersistedFavoriteSlotRowRejection> rejectedRows,
    required Iterable<PersistedFavoriteSlotRowAuditIssue> diagnostics,
  }) : decodedSlots = List.unmodifiable(decodedSlots),
       rejectedRows = List.unmodifiable(rejectedRows),
       diagnostics = List.unmodifiable(diagnostics),
       rejectedPersistedSlotIds = Set.unmodifiable(
         rejectedRows
             .map((rejection) => rejection.row.id)
             .where((id) => id > 0),
       );

  final List<FavoriteSlot> decodedSlots;
  final List<PersistedFavoriteSlotRowRejection> rejectedRows;
  final Set<int> rejectedPersistedSlotIds;
  final List<PersistedFavoriteSlotRowAuditIssue> diagnostics;
}

/// Safely decodes persisted favorite-slot rows without reading or writing
/// storage.
///
/// It refuses only rows that cannot be represented safely in the domain:
/// non-positive/duplicate persisted IDs and unknown channel enums. Invalid
/// page/index values or waveform references are intentionally preserved for
/// the existing slot validator and normalizer to diagnose and repair.
class PersistedFavoriteSlotRowAuditor {
  const PersistedFavoriteSlotRowAuditor();

  PersistedFavoriteSlotRowAuditResult audit(
    Iterable<PersistedFavoriteSlotRow> rows,
  ) {
    final snapshot = List<PersistedFavoriteSlotRow>.unmodifiable(rows);
    final positiveIdCounts = <int, int>{};
    for (final row in snapshot) {
      if (row.id > 0) {
        positiveIdCounts.update(
          row.id,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }

    final decoded = <FavoriteSlot>[];
    final rejected = <PersistedFavoriteSlotRowRejection>[];
    final diagnostics = <PersistedFavoriteSlotRowAuditIssue>[];
    for (final row in snapshot) {
      final issues = <PersistedFavoriteSlotRowAuditIssueKind>{};
      final channel = _parseChannel(row.channel);
      if (row.id <= 0) {
        issues.add(PersistedFavoriteSlotRowAuditIssueKind.invalidPersistedId);
      }
      if ((positiveIdCounts[row.id] ?? 0) > 1) {
        issues.add(PersistedFavoriteSlotRowAuditIssueKind.duplicatePersistedId);
      }
      if (channel == null) {
        issues.add(PersistedFavoriteSlotRowAuditIssueKind.unknownChannel);
      }
      if (issues.isNotEmpty) {
        rejected.add(
          PersistedFavoriteSlotRowRejection(row: row, issues: issues),
        );
        diagnostics.addAll([
          for (final issue in issues)
            PersistedFavoriteSlotRowAuditIssue(slotId: row.id, kind: issue),
        ]);
        continue;
      }
      decoded.add(
        FavoriteSlot(
          channel: channel!,
          page: row.page,
          index: row.index,
          waveformId: row.waveformId,
        ),
      );
    }

    return PersistedFavoriteSlotRowAuditResult(
      decodedSlots: decoded,
      rejectedRows: rejected,
      diagnostics: diagnostics,
    );
  }

  WaveformChannel? _parseChannel(String value) => switch (value) {
    'swing' => WaveformChannel.swing,
    'vibration' => WaveformChannel.vibration,
    _ => null,
  };
}
