import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest(
    'patrol setup smoke test',
    ($) async {
      await $.pumpWidgetAndSettle(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: Text('patrol-ready'),
            ),
          ),
        ),
      );

      expect($('patrol-ready'), findsOneWidget);
      if (!Platform.isMacOS) {
        await $.native.pressHome();
      }
    },
  );
}
