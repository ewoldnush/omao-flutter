@Tags(['real-fixture'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/subtitle_service.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';

import '../../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'real_fixture_format_support.dart';

void main() {
  for (final slot in _subtitleSlots) {
    test(
      'resonance.format.subtitle.${fixtureExtension(slot)}.parses-real-cues',
      () async {
        final fixture = await requireFixture(slot);
        final format = SubtitleFormat.values.byName(fixtureExtension(slot));
        final subtitleService = SubtitleService();
        final parsed = subtitleService.parse(
          SubtitleRef(
            id: 1,
            entryId: 1,
            language: 'default',
            filePath: fixture.file.path,
            format: format,
          ),
          await subtitleService.readTextFile(fixture.file.path),
        );

        final expectedLines = fixture.expected['lines'] as List;
        final expectedCues = fixture.expected['cues'] as List;
        expect(parsed.cues, isNotEmpty);
        for (final line in expectedLines.cast<String>()) {
          expect(parsed.cues.map((cue) => cue.text), contains(line));
        }
        for (final rawCue in expectedCues) {
          final cue = (rawCue as Map).cast<String, Object?>();
          expect(
            parsed.cues,
            contains(
              predicate<SubtitleCue>(
                (parsedCue) =>
                    parsedCue.start.inMilliseconds == cue['atMs'] &&
                    parsedCue.text == cue['text'],
              ),
            ),
          );
        }
      },
      skip: skipReasonForFixtureScenario(
        FlutterFixtureScenario.resonanceFormatSubtitle,
      ),
    );
  }
}

const _subtitleSlots = [
  FlutterFixtureSlot.resonanceFormatSubtitleSrt,
  FlutterFixtureSlot.resonanceFormatSubtitleVtt,
  FlutterFixtureSlot.resonanceFormatSubtitleLrc,
  FlutterFixtureSlot.resonanceFormatSubtitleSub,
  FlutterFixtureSlot.resonanceFormatSubtitleStl,
];
