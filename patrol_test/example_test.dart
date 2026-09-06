import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'support/patrol_harness.dart';

void main() {
  patrolTest(
    'smoke.setup.01: patrol setup and minimal widget',
    ($) async {
      await PatrolHarness.pumpReadyWidget($);

      expect($(PatrolHarness.readyLabel), findsOneWidget);
    },
  );
}
