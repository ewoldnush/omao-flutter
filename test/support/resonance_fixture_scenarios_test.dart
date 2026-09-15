import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:path/path.dart' as p;

import '../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'fixture_test_store.dart';
import 'resonance_fixture_scenarios.dart';
import 'test_database.dart';
import 'test_resources.dart';

void main() {
  test(
    'prepares a Flutter resonance fixture in a private imports directory',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final cacheRoot = await resources.temporaryDirectory(
        '.fixture_cache_',
        parent: Directory.current,
      );
      const audioContents = 'real audio fixture bytes';
      const subtitleContents = '[00:00.00]第一句\n[00:02.00]第二句';
      await _writeFile(cacheRoot, 'media/play-07.mp3', audioContents);
      await _writeFile(cacheRoot, 'text/play-07.lrc', subtitleContents);
      await _writeProfile(cacheRoot, {
        FlutterFixtureSlot.resonancePlaybackAudio: _entry(
          path: 'media/play-07.mp3',
          contents: audioContents,
        ),
        FlutterFixtureSlot.resonancePlaybackSubtitle: _entry(
          path: 'text/play-07.lrc',
          contents: subtitleContents,
          expected: {
            'lines': ['第一句', '第二句'],
            'cues': [
              {'atMs': 0, 'text': '第一句'},
            ],
          },
        ),
      });
      final imports = await ResonanceFixtureScenarios.createImportDirectory(
        resources,
      );
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final repository = ResonanceRepositoryImpl(
        database.db.resonanceDao,
        MediaPathResolver(
          importDirectory: imports.path,
          userRoot: imports.parent.path,
        ),
      );
      final cacheAudio = File(
        p.join(cacheRoot.path, 'blobs', _sha256(audioContents)),
      );
      final cacheSubtitle = File(
        p.join(cacheRoot.path, 'blobs', _sha256(subtitleContents)),
      );

      final prepared = await ResonanceFixtureScenarios.preparePlayback(
        fixtureStore: FixtureTestStore(
          FixtureTestStoreConfig(
            cacheDirectoryPath: cacheRoot.path,
            profileName: _profileName,
          ),
        ),
        scenario: FlutterFixtureScenario.resonancePlayback,
        repository: repository,
        importDirectory: imports,
      );

      expect(await cacheAudio.readAsString(), audioContents);
      expect(await cacheSubtitle.readAsString(), subtitleContents);
      expect(prepared.audioPath, startsWith(imports.path));
      expect(prepared.audioPath, isNot(cacheAudio.path));
      expect(await File(prepared.audioPath).readAsString(), audioContents);
      expect(prepared.entry.filePath, prepared.audioPath);
      expect(prepared.subtitle, isNotNull);
      expect(prepared.subtitle!.filePath, startsWith(imports.path));
      expect(prepared.subtitle!.filePath, isNot(cacheSubtitle.path));
      expect(
        await File(prepared.subtitle!.filePath).readAsString(),
        subtitleContents,
      );
      expect(
        (await repository.getSubtitlesForEntry(prepared.entry.id)).single,
        prepared.subtitle,
      );
      expect(prepared.parsedSubtitle!.cues.map((cue) => cue.text), [
        '第一句',
        '第二句',
      ]);

      final importsRoot = imports.parent;
      await resources.dispose();
      expect(await importsRoot.exists(), isFalse);
    },
  );
}

const _profileName = 'developer-local';

Map<String, Object?> _entry({
  required String path,
  required String contents,
  Map<String, Object?> expected = const {},
}) {
  return {
    'path': path,
    'sha256': sha256.convert(utf8.encode(contents)).toString(),
    'expected': expected,
  };
}

Future<void> _writeProfile(
  Directory cacheRoot,
  Map<FlutterFixtureSlot, Map<String, Object?>> slots,
) async {
  final profile = File(
    p.join(cacheRoot.path, 'profiles', '$_profileName.json'),
  );
  await profile.parent.create(recursive: true);
  await profile.writeAsString(
    jsonEncode({
      'id': _profileName,
      'schemaVersion': 1,
      'slots': {for (final entry in slots.entries) entry.key.name: entry.value},
    }),
  );
}

Future<void> _writeFile(
  Directory cacheRoot,
  String sourcePath,
  String contents,
) async {
  final file = File(p.join(cacheRoot.path, 'blobs', _sha256(contents)));
  await file.parent.create(recursive: true);
  await file.writeAsString(contents);
}

String _sha256(String contents) =>
    sha256.convert(utf8.encode(contents)).toString();
