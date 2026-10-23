import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/bundled_official_catalog_loader.dart';
import 'package:omao_app/features/controller/data/generated/controller_official_catalog_migration_index.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

void main() {
  group('BundledOfficialCatalogLoader', () {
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

  @override
  Future<ByteData> load(String key) async {
    final bytes = Uint8List.fromList(utf8.encode(_contents));
    return ByteData.sublistView(bytes);
  }
}
