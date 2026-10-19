import '../models/waveform.dart';

/// Raw, already-read waveform data before enum strings are converted to their
/// domain counterparts.
///
/// A DAO adapter may construct this from a Drift row. Keeping the enum fields
/// as strings lets initialization diagnose historical data rather than fail at
/// `Enum.values.byName` before the repair planner gets a chance to act.
class PersistedWaveformRow {
  PersistedWaveformRow({
    required this.id,
    required this.waveformKey,
    required this.name,
    required this.channel,
    required this.durationMs,
    required this.signalIntervalMs,
    required this.signalDelayMs,
    required this.kind,
    required this.isBuiltIn,
    Iterable<WaveformKeyframe> keyframes = const [],
    this.officialKey,
    this.contentRevision,
    this.createdAt,
    this.updatedAt,
  }) : keyframes = List.unmodifiable(keyframes);

  final int id;
  final String waveformKey;
  final String name;
  final String channel;
  final int durationMs;
  final int signalIntervalMs;
  final int signalDelayMs;
  final String kind;
  final String? officialKey;
  final int? contentRevision;
  final bool isBuiltIn;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final List<WaveformKeyframe> keyframes;
}

enum PersistedWaveformRowAuditIssueKind {
  invalidPersistedId,
  duplicatePersistedId,
  unknownChannel,
  unknownKind,
}

class PersistedWaveformRowAuditIssue {
  const PersistedWaveformRowAuditIssue({
    required this.waveformId,
    required this.kind,
  });

  final int waveformId;
  final PersistedWaveformRowAuditIssueKind kind;
}

class PersistedWaveformRowRejection {
  PersistedWaveformRowRejection({
    required this.row,
    required Iterable<PersistedWaveformRowAuditIssueKind> issues,
  }) : issues = Set.unmodifiable(issues);

  final PersistedWaveformRow row;
  final Set<PersistedWaveformRowAuditIssueKind> issues;
}

/// Immutable safe-decode result for a batch of persisted waveform rows.
///
/// [rejectedPersistedWaveformIds] includes only positive IDs, which are safe
/// for a later coordinator to use as deletion/slot-invalidation candidates.
class PersistedWaveformRowAuditResult {
  PersistedWaveformRowAuditResult({
    required Iterable<Waveform> decodedWaveforms,
    required Iterable<PersistedWaveformRowRejection> rejectedRows,
    required Iterable<PersistedWaveformRowAuditIssue> diagnostics,
  }) : decodedWaveforms = List.unmodifiable(decodedWaveforms),
       rejectedRows = List.unmodifiable(rejectedRows),
       diagnostics = List.unmodifiable(diagnostics),
       rejectedPersistedWaveformIds = Set.unmodifiable(
         rejectedRows
             .map((rejection) => rejection.row.id)
             .where((id) => id > 0),
       );

  final List<Waveform> decodedWaveforms;
  final List<PersistedWaveformRowRejection> rejectedRows;
  final Set<int> rejectedPersistedWaveformIds;
  final List<PersistedWaveformRowAuditIssue> diagnostics;
}

/// Safely decodes persisted waveform rows without reading or writing storage.
///
/// This is deliberately narrower than [WaveformContentValidator]: it answers
/// whether a raw storage row can become a domain [Waveform]. Playability,
/// identity semantics, duplicates and favorite-slot validity remain the
/// responsibility of the existing validators and planners.
class PersistedWaveformRowAuditor {
  const PersistedWaveformRowAuditor();

  PersistedWaveformRowAuditResult audit(Iterable<PersistedWaveformRow> rows) {
    final snapshot = List<PersistedWaveformRow>.unmodifiable(rows);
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
    final decoded = <Waveform>[];
    final rejected = <PersistedWaveformRowRejection>[];
    final diagnostics = <PersistedWaveformRowAuditIssue>[];

    for (final row in snapshot) {
      final issues = <PersistedWaveformRowAuditIssueKind>{};
      final channel = _parseChannel(row.channel);
      final kind = _parseKind(row.kind);
      if (row.id <= 0) {
        issues.add(PersistedWaveformRowAuditIssueKind.invalidPersistedId);
      }
      if ((positiveIdCounts[row.id] ?? 0) > 1) {
        issues.add(PersistedWaveformRowAuditIssueKind.duplicatePersistedId);
      }
      if (channel == null) {
        issues.add(PersistedWaveformRowAuditIssueKind.unknownChannel);
      }
      if (kind == null) {
        issues.add(PersistedWaveformRowAuditIssueKind.unknownKind);
      }
      if (issues.isNotEmpty) {
        rejected.add(PersistedWaveformRowRejection(row: row, issues: issues));
        diagnostics.addAll([
          for (final issue in issues)
            PersistedWaveformRowAuditIssue(waveformId: row.id, kind: issue),
        ]);
        continue;
      }

      decoded.add(
        Waveform(
          id: row.id,
          waveformKey: row.waveformKey,
          name: row.name,
          channel: channel!,
          durationMs: row.durationMs,
          signalIntervalMs: row.signalIntervalMs,
          signalDelayMs: row.signalDelayMs,
          kind: kind!,
          officialKey: row.officialKey,
          contentRevision: row.contentRevision,
          isBuiltIn: row.isBuiltIn,
          createdAt: row.createdAt,
          updatedAt: row.updatedAt,
          keyframes: row.keyframes,
        ),
      );
    }

    return PersistedWaveformRowAuditResult(
      decodedWaveforms: decoded,
      rejectedRows: rejected,
      diagnostics: diagnostics,
    );
  }

  WaveformChannel? _parseChannel(String value) => switch (value) {
    'swing' => WaveformChannel.swing,
    'vibration' => WaveformChannel.vibration,
    _ => null,
  };

  WaveformKind? _parseKind(String value) => switch (value) {
    'official' => WaveformKind.official,
    'custom' => WaveformKind.custom,
    _ => null,
  };
}
