import 'package:flutter_test/flutter_test.dart';

import '../../test_support/fixtures/fixture_protocol.dart';

void main() {
  test('parses a version-one profile and known slots', () {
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
    expect(profile.slots.keys, [FixtureSlot.resonancePlay02Audio]);
    expect(
      profile.slots[FixtureSlot.resonancePlay02Audio]!.expected['title'],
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

  test('scenario contracts cover one-file and multi-file test cases', () {
    expect(FixtureScenario.resonancePlay02.caseIds, ['resonance.play.02']);
    expect(FixtureScenario.resonancePlay02.requiredSlots, [
      FixtureSlot.resonancePlay02Audio,
    ]);
    expect(FixtureScenario.resonancePlay04.requiredSlots, [
      FixtureSlot.resonancePlay04Audio,
    ]);
    expect(FixtureScenario.resonancePlay07.caseIds, ['resonance.play.07']);
    expect(FixtureScenario.resonancePlay07.requiredSlots, [
      FixtureSlot.resonancePlay07Audio,
      FixtureSlot.resonancePlay07Subtitle,
    ]);
    expect(
      FixtureScenario.values.every((scenario) => scenario.purpose.isNotEmpty),
      isTrue,
    );
    expect(FixtureScenario.resonancePlay07.dataShape, '多文件');
    expect(
      fixtureContracts[FixtureSlot.resonancePlay07Subtitle]!.expectedFields.map(
        (field) => field.name,
      ),
      ['lines', 'cues'],
    );
    expect(
      fixtureContracts[FixtureSlot.resonancePlay07Subtitle]!
          .expectedFields
          .first
          .required,
      isTrue,
    );
  });
}
