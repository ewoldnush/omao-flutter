@Tags(['real-fixture'])
library;

import 'package:flutter_test/flutter_test.dart';

import '../../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'real_fixture_format_support.dart';

void main() {
  test(
    'resonance.format.cover.tiff.classifies-as-real-cover',
    () => expectFixtureClassifiesAsCover(
      FlutterFixtureSlot.resonanceFormatCoverTiff,
    ),
    skip: skipReasonForFixtureScenario(
      FlutterFixtureScenario.resonanceFormatCoverTiff,
    ),
  );
}
