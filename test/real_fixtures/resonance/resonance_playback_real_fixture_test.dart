@Tags(['real-fixture'])
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';
import 'package:path/path.dart' as p;

import '../../support/fixture_test_store.dart';
import '../../support/resonance_fixture_scenarios.dart';
import '../../support/test_database.dart';
import '../../support/test_resources.dart';
import '../../../test_support/fixtures/flutter_fixture_protocol.dart';

void main() {
  test(
    'resonance.real-fixture.play-02 persists a verified private audio copy',
    () async {
      final harness = await _prepare(FlutterFixtureScenario.resonancePlayback);
      addTearDown(harness.dispose);

      final prepared = harness.prepared;
      final fixture =
          prepared.fixtures[FlutterFixtureSlot.resonancePlaybackAudio];
      expect(await _sha256Of(File(prepared.audioPath)), fixture.sha256);
      expect(prepared.audioPath, startsWith(harness.importDirectory.path));
      expect(prepared.audioPath, isNot(fixture.file.path));
      expect(
        (await harness.repository.getEntry(prepared.entry.id))?.filePath,
        prepared.audioPath,
      );
      _expectPositiveDurationIfDeclared(fixture);
    },
    skip: _skipReasonFor(FlutterFixtureScenario.resonancePlayback),
  );

  test(
    'resonance.real-fixture.play-04 keeps source data outside the test user import',
    () async {
      final harness = await _prepare(FlutterFixtureScenario.resonancePlayback);
      addTearDown(harness.dispose);

      final prepared = harness.prepared;
      final fixture =
          prepared.fixtures[FlutterFixtureSlot.resonancePlaybackAudio];
      expect(await fixture.file.exists(), isTrue);
      expect(await _sha256Of(fixture.file), fixture.sha256);
      expect(await _sha256Of(File(prepared.audioPath)), fixture.sha256);
      expect(
        p.isWithin(harness.importDirectory.path, prepared.audioPath),
        isTrue,
      );
      expect(p.isWithin(fixture.file.parent.path, prepared.audioPath), isFalse);
      _expectPositiveDurationIfDeclared(fixture);
    },
    skip: _skipReasonFor(FlutterFixtureScenario.resonancePlayback),
  );

  test(
    'resonance.real-fixture.play-07 imports and parses declared LRC cues',
    () async {
      final harness = await _prepare(FlutterFixtureScenario.resonancePlayback);
      addTearDown(harness.dispose);

      final prepared = harness.prepared;
      final subtitleFixture =
          prepared.fixtures[FlutterFixtureSlot.resonancePlaybackSubtitle];
      final subtitle = prepared.subtitle;
      final parsed = prepared.parsedSubtitle;
      expect(subtitle, isNotNull);
      expect(parsed, isNotNull);
      expect(await _sha256Of(File(subtitle!.filePath)), subtitleFixture.sha256);
      expect(subtitle.filePath, startsWith(harness.importDirectory.path));
      expect(subtitle.filePath, isNot(subtitleFixture.file.path));
      expect(
        (await harness.repository.getSubtitlesForEntry(
          prepared.entry.id,
        )).single,
        subtitle,
      );

      final expectedLines = subtitleFixture.expected['lines'];
      expect(expectedLines, isA<List>());
      for (final line in (expectedLines! as List).cast<String>()) {
        expect(parsed!.cues.map((cue) => cue.text), contains(line));
      }

      final expectedCues = subtitleFixture.expected['cues'];
      if (expectedCues != null) {
        expect(expectedCues, isA<List>());
        for (final rawCue in expectedCues as List) {
          final cue = (rawCue as Map).cast<String, Object?>();
          expect(
            parsed!.cues,
            contains(
              predicate<SubtitleCue>(
                (parsedCue) =>
                    parsedCue.start.inMilliseconds == cue['atMs'] &&
                    parsedCue.text == cue['text'],
              ),
            ),
          );
        }
      }
    },
    skip: _skipReasonFor(FlutterFixtureScenario.resonancePlayback),
  );
}

Future<_Harness> _prepare(FlutterFixtureScenario scenario) async {
  final resources = TestResources();
  try {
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
    final prepared = await ResonanceFixtureScenarios.preparePlayback(
      fixtureStore: FixtureTestStore(FixtureTestStoreConfig.fromEnvironment()),
      scenario: scenario,
      repository: repository,
      importDirectory: imports,
    );
    return _Harness(resources, repository, imports, prepared);
  } catch (_) {
    await resources.dispose();
    rethrow;
  }
}

String? _skipReasonFor(FlutterFixtureScenario scenario) {
  if (Platform.environment['OMAO_REAL_FIXTURES'] != '1') {
    return '真实 fixture 未启用；使用 bash scripts/flutter_fixture_test.sh 运行。';
  }
  final selected = Platform.environment['FLUTTER_FIXTURE_SCENARIOS'] ?? '';
  if (selected.trim().isEmpty) return null;
  final scenarios = selected.split(',').map((value) => value.trim()).toSet();
  if (!scenarios.contains(scenario.name)) {
    return '本轮仅准备场景：$selected。';
  }
  return null;
}

void _expectPositiveDurationIfDeclared(ResolvedFlutterFixture fixture) {
  final duration = fixture.expected['minimumDurationSeconds'];
  if (duration == null) return;
  expect(duration, isA<int>());
  expect(duration as int, greaterThan(0));
}

Future<String> _sha256Of(File file) async {
  return (await sha256.bind(file.openRead()).first).toString();
}

class _Harness {
  const _Harness(
    this.resources,
    this.repository,
    this.importDirectory,
    this.prepared,
  );

  final TestResources resources;
  final ResonanceRepositoryImpl repository;
  final Directory importDirectory;
  final PreparedResonanceFixture prepared;

  Future<void> dispose() => resources.dispose();
}
