import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import '../support/patrol_extensions.dart';
import '../support/patrol_harness.dart';
import '../support/semantics_ids.dart';

void main() {
  patrolTest(
    'smoke.harness.01: native channel and finder',
    ($) async {
      await PatrolHarness.pumpReadyWidget($);
      expect($(PatrolHarness.readyLabel), findsOneWidget);
    },
  );

  patrolTest(
    'smoke.harness.02: semantics id finder resolves',
    ($) async {
      await $.pumpWidgetAndSettle(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Semantics(
            identifier: SemanticsIds.smokeHarnessSemanticsTarget,
            label: '发送验证码',
            button: true,
            child: const SizedBox(width: 48, height: 48),
          ),
        ),
      );
      $.expectSemanticsIdVisible(SemanticsIds.smokeHarnessSemanticsTarget);
    },
  );
}
