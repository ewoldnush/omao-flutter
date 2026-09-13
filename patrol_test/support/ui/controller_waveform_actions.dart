import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:patrol/patrol.dart';

import '../diagnostics/failure_snapshot.dart';
import '../patrol_extensions.dart';
import '../runtime/patrol_test_context.dart';
import '../semantics_ids.dart';

/// 控制器波形编辑页跨用例复用的等待与读回操作。
abstract final class ControllerWaveformActions {
  static Future<void> waitForConfigPage(PatrolIntegrationTester $) =>
      $.waitForSemanticsId('controller.waveform.edit.save');

  static Future<Waveform> waitForWaveformByName(
    PatrolIntegrationTester $,
    ProviderContainer container,
    String expectedName,
  ) async {
    final context = PatrolTestContext.requireFor(container);
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      final waveforms =
          await container.read(controllerRepositoryProvider).getAllWaveforms();
      for (final waveform in waveforms) {
        if (waveform.name == expectedName) return waveform;
      }
      await $.tester.pump(const Duration(milliseconds: 100));
    }
    throw TestFailure(
      '未在 10 秒内保存波形：$expectedName。'
      '${FailureSnapshot.context(context, $, semanticsIds: [SemanticsIds.controllerWaveformEditorSave], details: {'expectedName': expectedName})}',
    );
  }
}
