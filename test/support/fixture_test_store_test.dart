import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'fixture_test_store.dart';

void main() {
  late Directory cacheRoot;

  setUp(() async {
    cacheRoot = await Directory.systemTemp.createTemp('fixture_test_store_');
  });

  tearDown(() => cacheRoot.delete(recursive: true));

  test(
    'rejects a profile whose id differs from the configured profile',
    () async {
      await _writeProfile(cacheRoot, id: 'another-profile', slots: {});
      final store = _store(cacheRoot);

      await expectLater(
        store.require(FlutterFixtureSlot.resonancePlaybackAudio),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('名称不匹配'),
          ),
        ),
      );
    },
  );

  test(
    'rejects a scenario whose required slot is absent from the profile',
    () async {
      await _writeProfile(cacheRoot, slots: {});

      await expectLater(
        _store(
          cacheRoot,
        ).requireScenario(FlutterFixtureScenario.resonancePlayback),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('resonancePlaybackAudio'),
          ),
        ),
      );
    },
  );

  test(
    'rejects an unsafe profile path before resolving a cache file',
    () async {
      await _writeProfile(
        cacheRoot,
        slots: {
          FlutterFixtureSlot.resonancePlaybackAudio: _entry(
            path: '../outside.mp3',
            sha256: 'a' * 64,
          ),
        },
      );

      await expectLater(
        _store(cacheRoot).require(FlutterFixtureSlot.resonancePlaybackAudio),
        throwsFormatException,
      );
    },
  );

  test('rejects a missing cache file', () async {
    await _writeProfile(
      cacheRoot,
      slots: {
        FlutterFixtureSlot.resonancePlaybackAudio: _entry(
          path: 'media/missing.mp3',
          sha256: 'a' * 64,
        ),
      },
    );

    await expectLater(
      _store(cacheRoot).require(FlutterFixtureSlot.resonancePlaybackAudio),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('共享缓存文件不存在'),
        ),
      ),
    );
  });

  test('rejects a cached file whose sha256 differs from its profile', () async {
    await _writeBlob(cacheRoot, 'a' * 64, 'actual media');
    await _writeProfile(
      cacheRoot,
      slots: {
        FlutterFixtureSlot.resonancePlaybackAudio: _entry(
          path: 'media/audio.mp3',
          sha256: 'a' * 64,
        ),
      },
    );

    await expectLater(
      _store(cacheRoot).require(FlutterFixtureSlot.resonancePlaybackAudio),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('SHA-256 不匹配'),
        ),
      ),
    );
  });

  test('rejects an extension outside the slot contract', () async {
    const contents = 'plain text';
    await _writeFile(cacheRoot, 'media/audio.txt', contents);
    await _writeProfile(
      cacheRoot,
      slots: {
        FlutterFixtureSlot.resonancePlaybackAudio: _entry(
          path: 'media/audio.txt',
          sha256: _sha256(contents),
        ),
      },
    );

    await expectLater(
      _store(cacheRoot).require(FlutterFixtureSlot.resonancePlaybackAudio),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('不接受 .txt 文件'),
        ),
      ),
    );
  });

  test('resolves and verifies a multi-file Flutter scenario', () async {
    const contents = 'single real fixture bytes';
    await _writeFile(cacheRoot, 'media/play-02.mp3', contents);
    await _writeProfile(
      cacheRoot,
      slots: {
        FlutterFixtureSlot.resonancePlaybackAudio: _entry(
          path: 'media/play-02.mp3',
          sha256: _sha256(contents),
          expected: {'minimumDurationSeconds': 30},
        ),
      },
    );

    final scenario = await _store(
      cacheRoot,
    ).require(FlutterFixtureSlot.resonancePlaybackAudio);
    final audio = scenario;

    expect(audio.sourcePath, 'media/play-02.mp3');
    expect(await audio.file.readAsString(), contents);
    expect(audio.expected['minimumDurationSeconds'], 30);
  });

  test(
    'resolves a multi-file scenario as immutable verified fixtures',
    () async {
      const audioContents = 'real audio bytes';
      const subtitleContents = '[00:00.00]第一句\n[00:02.00]第二句';
      await _writeFile(cacheRoot, 'media/play-07.mp3', audioContents);
      await _writeFile(cacheRoot, 'text/play-07.lrc', subtitleContents);
      await _writeProfile(
        cacheRoot,
        slots: {
          FlutterFixtureSlot.resonancePlaybackAudio: _entry(
            path: 'media/play-07.mp3',
            sha256: _sha256(audioContents),
          ),
          FlutterFixtureSlot.resonancePlaybackSubtitle: _entry(
            path: 'text/play-07.lrc',
            sha256: _sha256(subtitleContents),
            expected: {
              'lines': ['第一句', '第二句'],
              'cues': [
                {'atMs': 0, 'text': '第一句'},
              ],
            },
          ),
        },
      );

      final scenario = await _store(
        cacheRoot,
      ).requireScenario(FlutterFixtureScenario.resonancePlayback);
      final subtitle = scenario[FlutterFixtureSlot.resonancePlaybackSubtitle];

      expect(scenario.fixtures.keys, {
        FlutterFixtureSlot.resonancePlaybackAudio,
        FlutterFixtureSlot.resonancePlaybackSubtitle,
      });
      expect(await subtitle.file.readAsString(), subtitleContents);
      expect(subtitle.expected['lines'], ['第一句', '第二句']);
      expect(
        () =>
            scenario.fixtures[FlutterFixtureSlot.resonancePlaybackAudio] =
                subtitle,
        throwsUnsupportedError,
      );
      expect(
        () => subtitle.expected['lines'] = const <String>[],
        throwsUnsupportedError,
      );
    },
  );
}

const _profileName = 'developer-local';

FixtureTestStore _store(Directory cacheRoot) {
  return FixtureTestStore(
    FixtureTestStoreConfig(
      cacheDirectoryPath: cacheRoot.path,
      profileName: _profileName,
    ),
  );
}

Map<String, Object?> _entry({
  required String path,
  required String sha256,
  Map<String, Object?> expected = const {},
}) {
  return {'path': path, 'sha256': sha256, 'expected': expected};
}

Future<void> _writeProfile(
  Directory cacheRoot, {
  String id = _profileName,
  required Map<FlutterFixtureSlot, Map<String, Object?>> slots,
}) async {
  final profile = File(
    p.join(cacheRoot.path, 'profiles', '$_profileName.json'),
  );
  await profile.parent.create(recursive: true);
  await profile.writeAsString(
    jsonEncode({
      'id': id,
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

Future<void> _writeBlob(
  Directory cacheRoot,
  String sha256,
  String contents,
) async {
  final file = File(p.join(cacheRoot.path, 'blobs', sha256));
  await file.parent.create(recursive: true);
  await file.writeAsString(contents);
}

String _sha256(String contents) =>
    sha256.convert(utf8.encode(contents)).toString();
