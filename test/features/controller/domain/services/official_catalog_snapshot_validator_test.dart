import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/bundled_official_waveform_catalog.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_snapshot_validator.dart';

void main() {
  const validator = OfficialCatalogSnapshotValidator();

  group('controller.official-catalog-snapshot', () {
    test('accepts-complete-authority', () {
      final snapshot = _validSnapshot(validator.validate(_catalog()));

      expect(snapshot.waveforms, hasLength(2));
      expect(snapshot.authorityByKey.keys, {
        'official.swing.1',
        'official.vibration.1',
      });
    });

    test('canonicalizes-blank-waveform-key', () {
      final snapshot = _validSnapshot(
        validator.validate(_catalog(swing: _waveform(waveformKey: '  '))),
      );

      expect(snapshot.waveforms.first.waveformKey, 'official.swing.1');
    });

    test('canonicalizes-trimmed-keys', () {
      final snapshot = _validSnapshot(
        validator.validate(
          _catalog(
            swing: _waveform(
              officialKey: ' official.swing.1 ',
              waveformKey: ' official.swing.1 ',
            ),
          ),
        ),
      );

      expect(snapshot.waveforms.first.officialKey, 'official.swing.1');
      expect(snapshot.waveforms.first.waveformKey, 'official.swing.1');
    });

    test('accepts-bundled-authority', () {
      final snapshot = _validSnapshot(
        validator.validate(BundledOfficialWaveformCatalog.buildAll()),
      );

      expect(snapshot.waveforms, isNotEmpty);
      expect(
        snapshot.waveforms.every(
          (waveform) => waveform.waveformKey == waveform.officialKey,
        ),
        isTrue,
      );
    });

    test('snapshots-input-and-returns-immutable-output', () {
      final input = _catalog();
      final snapshot = _validSnapshot(validator.validate(input));
      input.clear();

      expect(snapshot.waveforms, hasLength(2));
      expect(() => snapshot.waveforms.clear(), throwsUnsupportedError);
      expect(
        () => snapshot.authorityByKey['other'] = _waveform(),
        throwsUnsupportedError,
      );

      final invalid = _invalid(
        validator.validate(_catalog(swing: _waveform(name: ' '))),
      );
      expect(() => invalid.issues.clear(), throwsUnsupportedError);
    });

    test('rejects-empty-catalog', () {
      expect(_issueKinds(validator.validate(const [])), {
        OfficialCatalogSnapshotIssueKind.emptyCatalog,
      });
    });

    test('rejects-missing-swing-channel', () {
      final invalid = _invalid(
        validator.validate([_waveform(channel: WaveformChannel.vibration)]),
      );

      expect(_missingChannels(invalid), {WaveformChannel.swing});
    });

    test('rejects-missing-vibration-channel', () {
      final invalid = _invalid(validator.validate([_waveform()]));

      expect(_missingChannels(invalid), {WaveformChannel.vibration});
    });

    test('rejects-blank-official-key', () {
      for (final officialKey in <String?>[null, '', '   ']) {
        expect(
          _issueKinds(
            validator.validate(
              _catalog(
                swing: _waveform(
                  officialKey: officialKey,
                  omitOfficialKey: officialKey == null,
                ),
              ),
            ),
          ),
          contains(OfficialCatalogSnapshotIssueKind.officialKeyBlank),
        );
      }
    });

    test('rejects-duplicate-normalized-official-key', () {
      final result = validator.validate(
        _catalog(
          vibration: _waveform(
            channel: WaveformChannel.vibration,
            officialKey: ' official.swing.1 ',
            waveformKey: '',
          ),
        ),
      );

      expect(
        _issueKinds(result),
        contains(OfficialCatalogSnapshotIssueKind.officialKeyDuplicate),
      );
    });

    test('rejects-channel-mismatched-or-incomplete-official-key', () {
      for (final officialKey in ['official.vibration.1', 'official.swing.']) {
        expect(
          _issueKinds(
            validator.validate(
              _catalog(swing: _waveform(officialKey: officialKey)),
            ),
          ),
          contains(OfficialCatalogSnapshotIssueKind.officialKeyChannelMismatch),
        );
      }
    });

    test('rejects-conflicting-waveform-key', () {
      expect(
        _issueKinds(
          validator.validate(
            _catalog(swing: _waveform(waveformKey: 'official.swing.other')),
          ),
        ),
        contains(
          OfficialCatalogSnapshotIssueKind.officialKeyWaveformKeyMismatch,
        ),
      );
    });

    test('rejects-blank-name', () {
      expect(
        _issueKinds(validator.validate(_catalog(swing: _waveform(name: ' ')))),
        contains(OfficialCatalogSnapshotIssueKind.nameBlank),
      );
    });

    test('rejects-non-official-kind', () {
      expect(
        _issueKinds(
          validator.validate(
            _catalog(swing: _waveform(kind: WaveformKind.custom)),
          ),
        ),
        contains(OfficialCatalogSnapshotIssueKind.kindNotOfficial),
      );
    });

    test('rejects-built-in-flag-false', () {
      expect(
        _issueKinds(
          validator.validate(_catalog(swing: _waveform(isBuiltIn: false))),
        ),
        contains(OfficialCatalogSnapshotIssueKind.builtInFlagFalse),
      );
    });

    test('rejects-missing-or-nonpositive-revision', () {
      final expectedKinds = <int?, OfficialCatalogSnapshotIssueKind>{
        null: OfficialCatalogSnapshotIssueKind.contentRevisionMissing,
        0: OfficialCatalogSnapshotIssueKind.contentRevisionInvalid,
        -1: OfficialCatalogSnapshotIssueKind.contentRevisionInvalid,
      };
      for (final entry in expectedKinds.entries) {
        expect(
          _issueKinds(
            validator.validate(
              _catalog(swing: _waveform(contentRevision: entry.key)),
            ),
          ),
          contains(entry.value),
        );
      }
    });

    test('rejects-nonpositive-timing', () {
      final cases = [
        (
          _waveform(durationMs: 0),
          OfficialCatalogSnapshotIssueKind.durationInvalid,
        ),
        (
          _waveform(durationMs: -1),
          OfficialCatalogSnapshotIssueKind.durationInvalid,
        ),
        (
          _waveform(signalIntervalMs: 0),
          OfficialCatalogSnapshotIssueKind.signalIntervalInvalid,
        ),
        (
          _waveform(signalIntervalMs: -1),
          OfficialCatalogSnapshotIssueKind.signalIntervalInvalid,
        ),
        (
          _waveform(signalDelayMs: -1),
          OfficialCatalogSnapshotIssueKind.signalDelayInvalid,
        ),
      ];
      for (final (waveform, expectedIssue) in cases) {
        expect(
          _issueKinds(validator.validate(_catalog(swing: waveform))),
          contains(expectedIssue),
        );
      }
    });

    test('accepts-timing-boundaries', () {
      final snapshot = _validSnapshot(
        validator.validate(
          _catalog(
            swing: _waveform(
              durationMs: 1,
              signalIntervalMs: 1,
              signalDelayMs: 0,
              keyframes: const [WaveformKeyframe(timeMs: 0, value: 0)],
            ),
            vibration: _waveform(
              channel: WaveformChannel.vibration,
              durationMs: 1,
              signalIntervalMs: 1,
              signalDelayMs: 1,
              keyframes: const [WaveformKeyframe(timeMs: 0, value: 100)],
            ),
          ),
        ),
      );

      expect(snapshot.waveforms.map((waveform) => waveform.signalDelayMs), {
        0,
        1,
      });
    });

    test('rejects-empty-keyframes', () {
      expect(
        _issueKinds(
          validator.validate(_catalog(swing: _waveform(keyframes: const []))),
        ),
        contains(OfficialCatalogSnapshotIssueKind.keyframesEmpty),
      );
    });

    test('rejects-duplicate-keyframe-time', () {
      expect(
        _issueKinds(
          validator.validate(
            _catalog(
              swing: _waveform(
                keyframes: const [
                  WaveformKeyframe(timeMs: 1, value: 1),
                  WaveformKeyframe(timeMs: 1, value: 2),
                  WaveformKeyframe(timeMs: 1, value: 3),
                ],
              ),
            ),
          ),
        ),
        contains(OfficialCatalogSnapshotIssueKind.duplicateKeyframeTime),
      );
    });

    test('allows-nonzero-first-but-rejects-decreasing-keyframe-time', () {
      final nonzeroFirst = validator.validate(
        _catalog(
          swing: _waveform(
            keyframes: const [WaveformKeyframe(timeMs: 1, value: 50)],
          ),
        ),
      );
      final decreasing = _issueKinds(
        validator.validate(
          _catalog(
            swing: _waveform(
              keyframes: const [
                WaveformKeyframe(timeMs: 0, value: 50),
                WaveformKeyframe(timeMs: 100, value: 50),
                WaveformKeyframe(timeMs: 99, value: 50),
              ],
            ),
          ),
        ),
      );

      expect(nonzeroFirst, isA<ValidOfficialCatalogSnapshot>());
      expect(
        decreasing,
        contains(
          OfficialCatalogSnapshotIssueKind.keyframeTimeNotStrictlyIncreasing,
        ),
      );
    });

    test('rejects-duplicate-official-display-names-per-channel', () {
      final result = validator.validate([
        _waveform(name: 'Same'),
        _waveform(
          officialKey: 'official.swing.2',
          waveformKey: 'official.swing.2',
          name: ' Same ',
        ),
        _waveform(channel: WaveformChannel.vibration),
      ]);

      expect(
        _issueKinds(result),
        contains(OfficialCatalogSnapshotIssueKind.displayNameDuplicate),
      );
    });

    test('rejects-keyframe-time-outside-duration', () {
      for (final timeMs in [-1, 1001]) {
        expect(
          _issueKinds(
            validator.validate(
              _catalog(
                swing: _waveform(
                  keyframes: [WaveformKeyframe(timeMs: timeMs, value: 50)],
                ),
              ),
            ),
          ),
          contains(OfficialCatalogSnapshotIssueKind.keyframeTimeOutOfRange),
        );
      }
    });

    test('rejects-keyframe-value-outside-range', () {
      for (final value in [-1, 101]) {
        expect(
          _issueKinds(
            validator.validate(
              _catalog(
                swing: _waveform(
                  keyframes: [WaveformKeyframe(timeMs: 1, value: value)],
                ),
              ),
            ),
          ),
          contains(OfficialCatalogSnapshotIssueKind.keyframeValueOutOfRange),
        );
      }
    });

    test('accepts-keyframe-boundaries', () {
      final snapshot = _validSnapshot(
        validator.validate(
          _catalog(
            swing: _waveform(
              keyframes: const [
                WaveformKeyframe(timeMs: 0, value: 0),
                WaveformKeyframe(timeMs: 1000, value: 100),
              ],
            ),
          ),
        ),
      );

      expect(snapshot.waveforms.first.keyframes, hasLength(2));
    });

    test('reports-row-diagnostic-location', () {
      final invalid = _invalid(
        validator.validate(
          _catalog(
            swing: _waveform(officialKey: ' official.swing.1 ', name: ' '),
          ),
        ),
      );

      expect(
        invalid.issues,
        contains(
          isA<OfficialCatalogSnapshotIssue>()
              .having(
                (issue) => issue.kind,
                'kind',
                OfficialCatalogSnapshotIssueKind.nameBlank,
              )
              .having((issue) => issue.waveformIndex, 'waveformIndex', 0)
              .having(
                (issue) => issue.officialKey,
                'officialKey',
                'official.swing.1',
              ),
        ),
      );
    });

    test('collects-all-issues-without-partial-authority', () {
      final result = validator.validate(
        _catalog(
          swing: _waveform(name: ' '),
          vibration: _waveform(
            channel: WaveformChannel.vibration,
            waveformKey: 'official.vibration.other',
            contentRevision: 0,
          ),
        ),
      );

      expect(result, isA<InvalidOfficialCatalogSnapshot>());
      expect(_issueKinds(result), {
        OfficialCatalogSnapshotIssueKind.nameBlank,
        OfficialCatalogSnapshotIssueKind.officialKeyWaveformKeyMismatch,
        OfficialCatalogSnapshotIssueKind.contentRevisionInvalid,
      });
    });
  });
}

OfficialCatalogSnapshot _validSnapshot(
  OfficialCatalogSnapshotValidationResult result,
) {
  expect(result, isA<ValidOfficialCatalogSnapshot>());
  return (result as ValidOfficialCatalogSnapshot).snapshot;
}

InvalidOfficialCatalogSnapshot _invalid(
  OfficialCatalogSnapshotValidationResult result,
) {
  expect(result, isA<InvalidOfficialCatalogSnapshot>());
  return result as InvalidOfficialCatalogSnapshot;
}

Set<OfficialCatalogSnapshotIssueKind> _issueKinds(
  OfficialCatalogSnapshotValidationResult result,
) => _invalid(result).issues.map((issue) => issue.kind).toSet();

Set<WaveformChannel> _missingChannels(InvalidOfficialCatalogSnapshot result) =>
    result.issues
        .where(
          (issue) =>
              issue.kind == OfficialCatalogSnapshotIssueKind.missingChannel,
        )
        .map((issue) => issue.channel!)
        .toSet();

List<Waveform> _catalog({Waveform? swing, Waveform? vibration}) => [
  swing ?? _waveform(),
  vibration ?? _waveform(channel: WaveformChannel.vibration),
];

Waveform _waveform({
  WaveformChannel channel = WaveformChannel.swing,
  String? officialKey,
  bool omitOfficialKey = false,
  String? waveformKey,
  String? name,
  WaveformKind kind = WaveformKind.official,
  bool isBuiltIn = true,
  int? contentRevision = 1,
  int durationMs = 1000,
  int signalIntervalMs = 100,
  int signalDelayMs = 0,
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 50),
  ],
}) {
  final key = 'official.${channel.name}.1';
  return Waveform(
    id: 0,
    waveformKey: waveformKey ?? key,
    name: name ?? 'official ${channel.name}',
    channel: channel,
    durationMs: durationMs,
    signalIntervalMs: signalIntervalMs,
    signalDelayMs: signalDelayMs,
    kind: kind,
    officialKey: omitOfficialKey ? null : officialKey ?? key,
    contentRevision: contentRevision,
    isBuiltIn: isBuiltIn,
    keyframes: keyframes,
  );
}
