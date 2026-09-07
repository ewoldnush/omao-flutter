import 'package:flutter/material.dart';
import 'package:patrol/patrol.dart';

/// Patrol 环境冒烟用最小 Widget，不依赖 OMAO 业务与原生桥。
abstract final class PatrolHarness {
  static const readyLabel = 'patrol-ready';

  static Future<void> pumpReadyWidget(PatrolIntegrationTester $) async {
    await $.pumpWidgetAndSettle(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(readyLabel),
          ),
        ),
      ),
    );
  }
}
