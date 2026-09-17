@Tags(['real-fixture'])
library;

import 'package:flutter_test/flutter_test.dart';

import '../../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'real_fixture_format_support.dart';

void main() {
  test(
    'resonance.format.cover.jpeg.classifies-as-real-cover',
    () async {
      await expectFixtureClassifiesAsCover(
        FlutterFixtureSlot.resonanceFormatCoverJpeg,
      );
    },
    skip: skipReasonForFixtureScenario(
      FlutterFixtureScenario.resonanceFormatCoverJpeg,
    ),
  );

  test(
    'resonance.format.cover.png.classifies-as-real-cover',
    () async {
      await expectFixtureClassifiesAsCover(
        FlutterFixtureSlot.resonanceFormatCoverPng,
      );
    },
    skip: skipReasonForFixtureScenario(
      FlutterFixtureScenario.resonanceFormatCoverPng,
    ),
  );
}
