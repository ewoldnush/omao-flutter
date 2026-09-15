import 'package:flutter_test/flutter_test.dart';

import '../../test_support/fixtures/flutter_fixture_protocol.dart';

void main() {
  test('parses a version-one profile without owning runner slots', () {
    final profile = FixtureProfile.parse('''
{
  "id": "developer-local",
  "schemaVersion": 1,
  "slots": {
    "resonancePlay02Audio": {
      "path": "media/tagged.mp3",
      "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      "expected": {"title": "fixture title"}
    },
    "futureSlot": {
      "path": "media/future.bin",
      "sha256": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    }
  }
}
''');

    expect(profile.id, 'developer-local');
    expect(profile.slots.keys, ['resonancePlay02Audio', 'futureSlot']);
    expect(
      profile.slots['resonancePlay02Audio']!.expected['title'],
      'fixture title',
    );
  });

  test('rejects unsafe file paths and invalid checksums', () {
    expect(
      () => FixtureProfile.parse('''
{
  "id": "bad",
  "schemaVersion": 1,
  "slots": {
    "resonancePlay04Audio": {
      "path": "../outside.mp3",
      "sha256": "not-a-checksum"
    }
  }
}
'''),
      throwsFormatException,
    );
  });

  test('Flutter scenario contracts are independent from Patrol', () {
    expect(FlutterFixtureScenario.resonancePlayback.requiredSlots, [
      FlutterFixtureSlot.resonancePlaybackAudio,
      FlutterFixtureSlot.resonancePlaybackSubtitle,
    ]);
    expect(FlutterFixtureScenario.resonancePlayback.testPaths, [
      'test/real_fixtures/resonance',
    ]);
    expect(
      FlutterFixtureScenario.values.every(
        (scenario) => scenario.purpose.isNotEmpty,
      ),
      isTrue,
    );
    expect(FlutterFixtureScenario.resonancePlayback.dataShape, '多文件');
    expect(
      flutterFixtureContracts[FlutterFixtureSlot.resonancePlaybackSubtitle]!
          .expectedFields
          .map((field) => field.name),
      ['lines', 'cues'],
    );
    expect(
      flutterFixtureContracts[FlutterFixtureSlot.resonancePlaybackSubtitle]!
          .expectedFields
          .first
          .required,
      isTrue,
    );
  });
}
