import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/bundled_official_catalog_loader.dart';
import 'package:omao_app/features/controller/data/generated/controller_official_catalog_migration_index.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_snapshot_validator.dart';

void main() {
  test('controller.catalog.mio-loader.accepts-vibration-only', () async {
    final document = _baseDocument();
    final waveforms = document['waveforms'] as List<Map<String, Object?>>;
    waveforms.removeWhere((waveform) => waveform['channel'] == 'swing');
    final defaults = document['defaultFavoriteSlots'] as Map<String, Object?>;
    defaults.remove('swing');
    final bundle = _StringAssetBundle(jsonEncode(document));
    final snapshot =
        await BundledOfficialCatalogLoader(
          bundle: bundle,
          catalogAssetPath: 'mio.json',
          requiredChannels: const {WaveformChannel.vibration},
        ).load();
    expect(
      snapshot.catalog.every((w) => w.channel == WaveformChannel.vibration),
      isTrue,
    );
    expect(
      snapshot.defaultWaveformKeysByChannel[WaveformChannel.vibration],
      isNotEmpty,
    );
    expect(bundle.lastRequestedKey, 'mio.json');
  });

  test('controller.catalog.mio-loader.ignores-invalid-swing-content', () async {
    final document = _baseDocument();
    final waveforms = document['waveforms'] as List<Map<String, Object?>>;
    waveforms.firstWhere(
          (waveform) => waveform['channel'] == 'swing',
        )['durationMs'] =
        'invalid';
    (document['defaultFavoriteSlots'] as Map<String, Object?>)['swing'] = [
      'missing',
    ];
    final bundle = _StringAssetBundle(jsonEncode(document));
    final snapshot =
        await BundledOfficialCatalogLoader(
          bundle: bundle,
          requiredChannels: const {WaveformChannel.vibration},
        ).load();
    expect(
      snapshot.catalog.every((w) => w.channel == WaveformChannel.vibration),
      isTrue,
    );
    await expectLater(
      BundledOfficialCatalogLoader(bundle: bundle).load(),
      throwsFormatException,
    );
  });
  group('BundledOfficialCatalogLoader', () {
    testWidgets('controller.catalog.mio-loader.loads-independent-asset', (
      tester,
    ) async {
      final snapshot =
          await const BundledOfficialCatalogLoader(
            catalogAssetPath: BundledOfficialCatalogLoader.mioAssetPath,
            requiredChannels: {WaveformChannel.vibration},
          ).load();

      expect(snapshot.catalog, isNotEmpty);
      expect(
        snapshot.catalog.every(
          (waveform) => waveform.channel == WaveformChannel.vibration,
        ),
        isTrue,
      );
      expect(
        snapshot.defaultWaveformKeysByChannel[WaveformChannel.vibration],
        hasLength(12),
      );
      expect(
        const OfficialCatalogSnapshotValidator().validate(
          snapshot.catalog,
          requiredChannels: const {WaveformChannel.vibration},
        ),
        isA<ValidOfficialCatalogSnapshot>(),
      );
    });

    testWidgets('loads the packaged catalog and its default layouts', (
      tester,
    ) async {
      final snapshot = await const BundledOfficialCatalogLoader().load();

      expect(snapshot.schemaVersion, 1);
      expect(snapshot.catalogRevision, greaterThan(0));
      expect(snapshot.catalogHash, isNotEmpty);
      expect(
        snapshot.catalogRevision,
        ControllerOfficialCatalogMigrationIndex.catalogRevision,
      );
      expect(
        snapshot.catalogHash,
        ControllerOfficialCatalogMigrationIndex.catalogHash,
      );
      expect(snapshot.catalog, hasLength(24));
      expect(
        snapshot.catalog.every(
          (waveform) =>
              waveform.kind == WaveformKind.official &&
              waveform.officialKey != null &&
              waveform.isBuiltIn,
        ),
        isTrue,
      );
      expect(
        snapshot.defaultWaveformKeysByChannel[WaveformChannel.swing],
        hasLength(12),
      );
      expect(
        snapshot.defaultWaveformKeysByChannel[WaveformChannel.vibration],
        hasLength(12),
      );
    });

    test('canonical hash ignores JSON formatting', () async {
      final first =
          await BundledOfficialCatalogLoader(
            bundle: _StringAssetBundle(_document(indent: null)),
          ).load();
      final second =
          await BundledOfficialCatalogLoader(
            bundle: _StringAssetBundle(_document(indent: '    ')),
          ).load();

      expect(first.catalogHash, second.catalogHash);
    });

    test('rejects a default slot that references another channel', () async {
      final document = _baseDocument();
      (document['defaultFavoriteSlots'] as Map<String, Object?>)['swing'] = [
        'official.vibration.1',
      ];

      await expectLater(
        BundledOfficialCatalogLoader(
          bundle: _StringAssetBundle(jsonEncode(document)),
        ).load(),
        throwsFormatException,
      );
    });

    test('rejects duplicate official keys', () async {
      final document = _baseDocument();
      final waveforms = document['waveforms'] as List<Map<String, Object?>>;
      waveforms.add(Map<String, Object?>.from(waveforms.first));

      await expectLater(
        BundledOfficialCatalogLoader(
          bundle: _StringAssetBundle(jsonEncode(document)),
        ).load(),
        throwsFormatException,
      );
    });
  });
}

String _document({String? indent}) =>
    indent == null
        ? jsonEncode(_baseDocument())
        : JsonEncoder.withIndent(indent).convert(_baseDocument());

Map<String, Object?> _baseDocument() => {
  'schemaVersion': 1,
  'catalogRevision': 1,
  'waveforms': <Map<String, Object?>>[
    <String, Object?>{
      'officialKey': 'official.swing.1',
      'channel': 'swing',
      'name': '摇摆',
      'durationMs': 1000,
      'signalIntervalMs': 200,
      'signalDelayMs': 0,
      'contentRevision': 1,
      'keyframes': [
        [1000, 15],
      ],
    },
    <String, Object?>{
      'officialKey': 'official.vibration.1',
      'channel': 'vibration',
      'name': '震动',
      'durationMs': 1000,
      'signalIntervalMs': 200,
      'signalDelayMs': 0,
      'contentRevision': 1,
      'keyframes': [
        [1000, 15],
      ],
    },
  ],
  'defaultFavoriteSlots': {
    'swing': ['official.swing.1'],
    'vibration': ['official.vibration.1'],
  },
};

class _StringAssetBundle extends CachingAssetBundle {
  _StringAssetBundle(this._contents);

  final String _contents;
  String? lastRequestedKey;

  @override
  Future<ByteData> load(String key) async {
    lastRequestedKey = key;
    final bytes = Uint8List.fromList(utf8.encode(_contents));
    return ByteData.sublistView(bytes);
  }
}
