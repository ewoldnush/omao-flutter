import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_identity_classifier.dart';

void main() {
  const classifier = OfficialIdentityClassifier();
  final authority = {
    'official.swing.1': _waveform(
      id: 100,
      channel: WaveformChannel.swing,
      kind: WaveformKind.official,
      officialKey: 'official.swing.1',
    ),
    'official.vibration.1': _waveform(
      id: 101,
      channel: WaveformChannel.vibration,
      kind: WaveformKind.official,
      officialKey: 'official.vibration.1',
    ),
  };

  group('OfficialIdentityClassifier', () {
    test('classifies an exact officialKey match as official', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 1,
          kind: WaveformKind.custom,
          officialKey: 'official.swing.1',
        ),
        authorityByKey: authority,
      );

      expect(result.kind, OfficialIdentityKind.official);
      expect(result.authorityOfficialKey, 'official.swing.1');
      expect(result.reason, OfficialIdentityReason.officialKeyMatched);
    });

    test('uses waveformKey when an old row lacks officialKey', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 2,
          kind: WaveformKind.custom,
          waveformKey: 'official.swing.1',
        ),
        authorityByKey: authority,
      );

      expect(result.kind, OfficialIdentityKind.official);
      expect(result.authorityOfficialKey, 'official.swing.1');
      expect(result.reason, OfficialIdentityReason.waveformKeyMatched);
    });

    test('prefers an exact officialKey over a conflicting waveformKey', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 9,
          kind: WaveformKind.custom,
          officialKey: 'official.swing.1',
          waveformKey: 'official.vibration.1',
        ),
        authorityByKey: authority,
      );

      expect(result.kind, OfficialIdentityKind.official);
      expect(result.authorityOfficialKey, 'official.swing.1');
      expect(result.reason, OfficialIdentityReason.officialKeyMatched);
    });

    test('uses a validated legacy key alias', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 3,
          kind: WaveformKind.official,
          officialKey: 'official.swing.retired',
        ),
        authorityByKey: authority,
        legacyOfficialKeyAliases: const {
          'official.swing.retired': 'official.swing.1',
        },
      );

      expect(result.kind, OfficialIdentityKind.official);
      expect(result.authorityOfficialKey, 'official.swing.1');
      expect(result.reason, OfficialIdentityReason.legacyKeyAliasMatched);
    });

    test('uses a legacy key alias from waveformKey', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 10,
          kind: WaveformKind.custom,
          waveformKey: 'official.swing.retired',
        ),
        authorityByKey: authority,
        legacyOfficialKeyAliases: const {
          'official.swing.retired': 'official.swing.1',
        },
      );

      expect(result.kind, OfficialIdentityKind.official);
      expect(result.authorityOfficialKey, 'official.swing.1');
      expect(result.reason, OfficialIdentityReason.legacyKeyAliasMatched);
    });

    test('does not trust an alias whose target is outside Authority', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 4,
          kind: WaveformKind.official,
          officialKey: 'official.swing.retired',
        ),
        authorityByKey: authority,
        legacyOfficialKeyAliases: const {
          'official.swing.retired': 'official.swing.missing',
        },
      );

      expect(result.kind, OfficialIdentityKind.unrecognizedHistoricalOfficial);
      expect(result.reason, OfficialIdentityReason.officialHistoryEvidence);
      expect(result.hasAuthorityMatch, isFalse);
    });

    test('classifies unknown official history without an Authority match', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 5,
          kind: WaveformKind.official,
          officialKey: 'official.swing.removed',
        ),
        authorityByKey: authority,
      );

      expect(result.kind, OfficialIdentityKind.unrecognizedHistoricalOfficial);
      expect(result.reason, OfficialIdentityReason.officialHistoryEvidence);
    });

    test('classifies kind official alone as historical official evidence', () {
      final result = classifier.classify(
        waveform: _waveform(id: 13, kind: WaveformKind.official),
        authorityByKey: authority,
      );

      expect(result.kind, OfficialIdentityKind.unrecognizedHistoricalOfficial);
      expect(result.reason, OfficialIdentityReason.officialHistoryEvidence);
      expect(result.hasAuthorityMatch, isFalse);
    });

    test('does not use deprecated isBuiltIn as official evidence', () {
      final result = classifier.classify(
        waveform: _waveform(id: 6, kind: WaveformKind.custom, isBuiltIn: true),
        authorityByKey: authority,
      );

      expect(result.kind, OfficialIdentityKind.custom);
      expect(result.reason, OfficialIdentityReason.explicitCustom);
    });

    test('treats an unknown official namespace waveformKey as history', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 11,
          kind: WaveformKind.custom,
          waveformKey: 'official.swing.removed',
        ),
        authorityByKey: authority,
      );

      expect(result.kind, OfficialIdentityKind.unrecognizedHistoricalOfficial);
      expect(result.reason, OfficialIdentityReason.officialHistoryEvidence);
    });

    test('treats an unknown official namespace officialKey as history', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 14,
          kind: WaveformKind.custom,
          officialKey: 'official.swing.removed',
        ),
        authorityByKey: authority,
      );

      expect(result.kind, OfficialIdentityKind.unrecognizedHistoricalOfficial);
      expect(result.reason, OfficialIdentityReason.officialHistoryEvidence);
    });

    test(
      'classifies explicit custom data without official evidence as custom',
      () {
        final result = classifier.classify(
          waveform: _waveform(
            id: 7,
            kind: WaveformKind.custom,
            waveformKey: 'custom:user-created',
          ),
          authorityByKey: authority,
        );

        expect(result.kind, OfficialIdentityKind.custom);
        expect(result.reason, OfficialIdentityReason.explicitCustom);
      },
    );

    test(
      'normalizes a blank officialKey before classifying explicit custom',
      () {
        final result = classifier.classify(
          waveform: _waveform(
            id: 12,
            kind: WaveformKind.custom,
            officialKey: '  ',
            waveformKey: 'custom:blank-official-key',
          ),
          authorityByKey: authority,
        );

        expect(result.kind, OfficialIdentityKind.custom);
        expect(result.reason, OfficialIdentityReason.explicitCustom);
      },
    );

    test('trims non-empty persisted keys before exact and alias matching', () {
      final exact = classifier.classify(
        waveform: _waveform(
          id: 15,
          kind: WaveformKind.custom,
          officialKey: ' official.swing.1 ',
        ),
        authorityByKey: authority,
      );
      final alias = classifier.classify(
        waveform: _waveform(
          id: 16,
          kind: WaveformKind.custom,
          waveformKey: ' official.swing.retired ',
        ),
        authorityByKey: authority,
        legacyOfficialKeyAliases: const {
          'official.swing.retired': 'official.swing.1',
        },
      );

      expect(exact.kind, OfficialIdentityKind.official);
      expect(exact.reason, OfficialIdentityReason.officialKeyMatched);
      expect(alias.kind, OfficialIdentityKind.official);
      expect(alias.reason, OfficialIdentityReason.legacyKeyAliasMatched);
    });

    test('prefers an officialKey alias over a waveformKey alias', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 17,
          kind: WaveformKind.custom,
          officialKey: 'official.swing.retired',
          waveformKey: 'official.vibration.retired',
        ),
        authorityByKey: authority,
        legacyOfficialKeyAliases: const {
          'official.swing.retired': 'official.swing.1',
          'official.vibration.retired': 'official.vibration.1',
        },
      );

      expect(result.kind, OfficialIdentityKind.official);
      expect(result.authorityOfficialKey, 'official.swing.1');
      expect(result.reason, OfficialIdentityReason.legacyKeyAliasMatched);
    });

    test('prefers an exact match over an alias match', () {
      final result = classifier.classify(
        waveform: _waveform(
          id: 18,
          kind: WaveformKind.custom,
          officialKey: 'official.vibration.retired',
          waveformKey: 'official.swing.1',
        ),
        authorityByKey: authority,
        legacyOfficialKeyAliases: const {
          'official.vibration.retired': 'official.vibration.1',
        },
      );

      expect(result.kind, OfficialIdentityKind.official);
      expect(result.authorityOfficialKey, 'official.swing.1');
      expect(result.reason, OfficialIdentityReason.waveformKeyMatched);
    });

    test(
      'classifies conflicting custom data with an unknown officialKey as ambiguous',
      () {
        final result = classifier.classify(
          waveform: _waveform(
            id: 8,
            kind: WaveformKind.custom,
            officialKey: 'not-an-official-key',
          ),
          authorityByKey: authority,
        );

        expect(result.kind, OfficialIdentityKind.ambiguous);
        expect(
          result.reason,
          OfficialIdentityReason.insufficientOrConflictingEvidence,
        );
      },
    );
  });
}

Waveform _waveform({
  required int id,
  WaveformChannel channel = WaveformChannel.swing,
  WaveformKind kind = WaveformKind.custom,
  String waveformKey = '',
  String? officialKey,
  bool isBuiltIn = false,
}) => Waveform(
  id: id,
  waveformKey: waveformKey,
  name: 'waveform-$id',
  channel: channel,
  kind: kind,
  officialKey: officialKey,
  isBuiltIn: isBuiltIn,
);
