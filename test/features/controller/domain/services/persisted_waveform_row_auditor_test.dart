import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/persisted_waveform_row_auditor.dart';

void main() {
  const auditor = PersistedWaveformRowAuditor();

  group('controller.persisted-waveform-row-auditor', () {
    test('decodes-supported-enums-and-preserves-persisted-content', () {
      final result = auditor.audit([
        _row(
          id: 1,
          channel: 'swing',
          kind: 'official',
          waveformKey: 'official.swing.one',
          officialKey: 'official.swing.one',
          contentRevision: 2,
          isBuiltIn: true,
          keyframes: const [
            WaveformKeyframe(timeMs: 0, value: 0),
            WaveformKeyframe(timeMs: 100, value: 50),
          ],
        ),
        _row(
          id: 2,
          channel: 'vibration',
          kind: 'custom',
          waveformKey: 'custom:two',
          officialKey: null,
          contentRevision: null,
          isBuiltIn: false,
        ),
      ]);

      expect(result.rejectedRows, isEmpty);
      expect(result.diagnostics, isEmpty);
      expect(result.rejectedPersistedWaveformIds, isEmpty);
      expect(result.decodedWaveforms, [
        isA<Waveform>()
            .having((item) => item.id, 'id', 1)
            .having((item) => item.channel, 'channel', WaveformChannel.swing)
            .having((item) => item.kind, 'kind', WaveformKind.official)
            .having((item) => item.keyframes, 'keyframes', const [
              WaveformKeyframe(timeMs: 0, value: 0),
              WaveformKeyframe(timeMs: 100, value: 50),
            ]),
        isA<Waveform>()
            .having(
              (item) => item.channel,
              'channel',
              WaveformChannel.vibration,
            )
            .having((item) => item.kind, 'kind', WaveformKind.custom),
      ]);
    });

    test('rejects-an-unknown-channel-without-dropping-decodable-neighbors', () {
      final result = auditor.audit([
        _row(id: 10, channel: 'pulse'),
        _row(id: 11, channel: 'swing'),
      ]);

      expect(result.decodedWaveforms.map((item) => item.id), [11]);
      expect(result.rejectedPersistedWaveformIds, {10});
      expect(result.rejectedRows.single.issues, {
        PersistedWaveformRowAuditIssueKind.unknownChannel,
      });
      expect(
        result.diagnostics.map((item) => (item.waveformId, item.kind)).toSet(),
        {(10, PersistedWaveformRowAuditIssueKind.unknownChannel)},
      );
    });

    test('rejects-an-unknown-kind-without-using-domain-by-name', () {
      final result = auditor.audit([_row(id: 12, kind: 'legacy')]);

      expect(result.decodedWaveforms, isEmpty);
      expect(result.rejectedPersistedWaveformIds, {12});
      expect(result.rejectedRows.single.issues, {
        PersistedWaveformRowAuditIssueKind.unknownKind,
      });
    });

    test('collects-all-structural-decode-issues-for-one-row', () {
      final result = auditor.audit([
        _row(id: 0, channel: ' swing ', kind: 'unsupported'),
      ]);

      expect(result.decodedWaveforms, isEmpty);
      expect(result.rejectedPersistedWaveformIds, isEmpty);
      expect(result.rejectedRows.single.issues, {
        PersistedWaveformRowAuditIssueKind.invalidPersistedId,
        PersistedWaveformRowAuditIssueKind.unknownChannel,
        PersistedWaveformRowAuditIssueKind.unknownKind,
      });
      expect(result.diagnostics, hasLength(3));
    });

    test('rejects-every-row-that-shares-a-persisted-id', () {
      final result = auditor.audit([
        _row(id: 21, waveformKey: 'custom:first'),
        _row(id: 21, waveformKey: 'custom:second'),
      ]);

      expect(result.decodedWaveforms, isEmpty);
      expect(result.rejectedPersistedWaveformIds, {21});
      expect(result.rejectedRows, hasLength(2));
      expect(
        result.rejectedRows.every(
          (row) => row.issues.contains(
            PersistedWaveformRowAuditIssueKind.duplicatePersistedId,
          ),
        ),
        isTrue,
      );
    });

    test('snapshots-keyframes-and-returns-immutable-result-collections', () {
      final keyframes = <WaveformKeyframe>[
        const WaveformKeyframe(timeMs: 0, value: 10),
      ];
      final row = _row(id: 20, keyframes: keyframes);
      keyframes.add(const WaveformKeyframe(timeMs: 100, value: 20));

      final result = auditor.audit([row]);

      expect(result.decodedWaveforms.single.keyframes, hasLength(1));
      expect(
        () => result.decodedWaveforms.add(_waveform()),
        throwsUnsupportedError,
      );
      expect(
        () => result.diagnostics.add(
          const PersistedWaveformRowAuditIssue(
            waveformId: 1,
            kind: PersistedWaveformRowAuditIssueKind.unknownKind,
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('preserves-all-raw-scalar-and-nullable-fields', () {
      final createdAt = DateTime.utc(2026, 1, 2, 3, 4, 5);
      final updatedAt = DateTime.utc(2026, 2, 3, 4, 5, 6);
      final row = PersistedWaveformRow(
        id: 22,
        waveformKey: ' custom: raw ',
        name: '  Raw persisted name  ',
        channel: 'swing',
        durationMs: 999,
        signalIntervalMs: 333,
        signalDelayMs: 12,
        kind: 'custom',
        officialKey: ' official.raw ',
        contentRevision: 7,
        isBuiltIn: true,
        createdAt: createdAt,
        updatedAt: updatedAt,
        keyframes: const [WaveformKeyframe(timeMs: 3, value: 87)],
      );

      final waveform = auditor.audit([row]).decodedWaveforms.single;

      expect(waveform.id, 22);
      expect(waveform.waveformKey, ' custom: raw ');
      expect(waveform.name, '  Raw persisted name  ');
      expect(waveform.durationMs, 999);
      expect(waveform.signalIntervalMs, 333);
      expect(waveform.signalDelayMs, 12);
      expect(waveform.officialKey, ' official.raw ');
      expect(waveform.contentRevision, 7);
      expect(waveform.isBuiltIn, isTrue);
      expect(waveform.createdAt, createdAt);
      expect(waveform.updatedAt, updatedAt);
      expect(waveform.keyframes, const [
        WaveformKeyframe(timeMs: 3, value: 87),
      ]);
    });

    test('defers-content-and-identity-validation', () {
      final result = auditor.audit([
        _row(
          id: 23,
          waveformKey: ' ',
          name: ' ',
          durationMs: 0,
          signalIntervalMs: 0,
          signalDelayMs: -1,
          officialKey: 'official.swing.mismatched',
          isBuiltIn: true,
          keyframes: const [WaveformKeyframe(timeMs: -1, value: 101)],
        ),
      ]);

      expect(result.rejectedRows, isEmpty);
      expect(result.diagnostics, isEmpty);
      expect(result.decodedWaveforms.single.id, 23);
    });

    test('empty-snapshot-returns-an-empty-immutable-result', () {
      final result = auditor.audit(const []);

      expect(result.decodedWaveforms, isEmpty);
      expect(result.rejectedRows, isEmpty);
      expect(result.rejectedPersistedWaveformIds, isEmpty);
      expect(result.diagnostics, isEmpty);
      expect(
        () => result.decodedWaveforms.add(_waveform()),
        throwsUnsupportedError,
      );
    });

    test('returns-all-rejection-collections-immutable', () {
      final result = auditor.audit([_row(id: 24, channel: 'unknown')]);
      final rejection = result.rejectedRows.single;

      expect(() => result.rejectedRows.add(rejection), throwsUnsupportedError);
      expect(
        () => rejection.issues.add(
          PersistedWaveformRowAuditIssueKind.invalidPersistedId,
        ),
        throwsUnsupportedError,
      );
      expect(
        () => result.rejectedPersistedWaveformIds.add(25),
        throwsUnsupportedError,
      );
      expect(
        () => result.diagnostics.add(
          const PersistedWaveformRowAuditIssue(
            waveformId: 24,
            kind: PersistedWaveformRowAuditIssueKind.unknownKind,
          ),
        ),
        throwsUnsupportedError,
      );
    });
  });
}

PersistedWaveformRow _row({
  required int id,
  String waveformKey = 'custom:one',
  String name = 'Saved waveform',
  String channel = 'swing',
  int durationMs = 800,
  int signalIntervalMs = 100,
  int signalDelayMs = 0,
  String kind = 'custom',
  String? officialKey,
  int? contentRevision,
  bool isBuiltIn = false,
  Iterable<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 10),
  ],
}) => PersistedWaveformRow(
  id: id,
  waveformKey: waveformKey,
  name: name,
  channel: channel,
  durationMs: durationMs,
  signalIntervalMs: signalIntervalMs,
  signalDelayMs: signalDelayMs,
  kind: kind,
  officialKey: officialKey,
  contentRevision: contentRevision,
  isBuiltIn: isBuiltIn,
  keyframes: keyframes,
);

Waveform _waveform() => const Waveform(
  id: 99,
  waveformKey: 'custom:replacement',
  name: 'Replacement',
  channel: WaveformChannel.swing,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  keyframes: [WaveformKeyframe(timeMs: 0, value: 10)],
);
