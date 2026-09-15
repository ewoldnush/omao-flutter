import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/widgets/edit_waveforms_preset_panel.dart';
import 'package:patrol/patrol.dart';

import '../diagnostics/failure_snapshot.dart';
import '../patrol_extensions.dart';
import '../runtime/patrol_test_context.dart';
import '../semantics_ids.dart';

/// 控制器波形编辑页跨用例复用的等待与读回操作。
abstract final class ControllerWaveformActions {
  static Future<void> waitForConfigPage(
    PatrolIntegrationTester $,
    ProviderContainer container,
  ) => _withSnapshot(
    $,
    container,
    semanticsIds: [SemanticsIds.controllerWaveformEditorSave],
    operation:
        () => $.waitForSemanticsId(SemanticsIds.controllerWaveformEditorSave),
  );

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

  /// 将控制器页目标滚入可交互区域。
  static Future<void> scrollControllerUntilVisible(
    PatrolIntegrationTester $,
    ProviderContainer container,
    String identifier,
  ) => _withSnapshot(
    $,
    container,
    semanticsIds: [SemanticsIds.controllerContentScroll, identifier],
    details: {'target': identifier},
    operation: () async {
      await $.waitForSemanticsId(SemanticsIds.controllerContentScroll);
      final scrollable = find.descendant(
        of: $.semanticsId(SemanticsIds.controllerContentScroll),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      expect(scrollable, findsOneWidget);
      final target = $.semanticsId(identifier);
      if (target.evaluate().isNotEmpty) {
        await $.tester.ensureVisible(target);
        await $.tester.pump();
        if (target.hitTestable().evaluate().isNotEmpty) return;
      }
      await $.scrollUntilSemanticsIdVisible(identifier, scrollable);
    },
  );

  static Future<void> scrollControllerToVibration(
    PatrolIntegrationTester $,
    ProviderContainer container,
  ) => scrollControllerUntilVisible(
    $,
    container,
    SemanticsIds.controllerVibrationWaveformSettings,
  );

  static Future<void> selectControllerWaveform(
    PatrolIntegrationTester $,
    ProviderContainer container, {
    required String channel,
    required int index,
    int page = 0,
  }) => _withSnapshot(
    $,
    container,
    semanticsIds: [
      SemanticsIds.controllerWaveformPageFor(channel, page),
      SemanticsIds.controllerWaveformItemFor(channel, page, index),
    ],
    details: {'channel': channel, 'page': page, 'index': index},
    operation: () async {
      final pageIdentifier = SemanticsIds.controllerWaveformPageFor(
        channel,
        page,
      );
      await scrollControllerUntilVisible($, container, pageIdentifier);
      await $.tapById(pageIdentifier);
      $.expectSemanticsIdSelected(pageIdentifier, selected: true);
      final itemIdentifier = SemanticsIds.controllerWaveformItemFor(
        channel,
        page,
        index,
      );
      await $.tapById(itemIdentifier);
      await $.tester.pump(const Duration(milliseconds: 300));
      $.expectSemanticsIdSelected(itemIdentifier, selected: true);
    },
  );

  static Future<void> selectStrength(
    PatrolIntegrationTester $,
    ProviderContainer container,
    String identifier, {
    required int index,
    String? expectedValue,
  }) => _withSnapshot(
    $,
    container,
    semanticsIds: [identifier],
    details: {
      'strengthIdentifier': identifier,
      'strengthIndex': index,
      'expectedValue': expectedValue,
    },
    operation: () async {
      await scrollControllerUntilVisible($, container, identifier);
      await $.waitForSemanticsId(identifier);
      await $.waitForSemanticsIdEnabled(identifier);
      final rect = $.tester.getRect($.semanticsId(identifier));
      final dx =
          index == 3 ? rect.right - 4 : rect.left + rect.width * (index / 3);
      await $.tester.tapAt(Offset(dx, rect.top + 20));
      await $.tester.pump(const Duration(milliseconds: 300));
      if (expectedValue != null) {
        expect(
          $.tester.getSemantics($.semanticsId(identifier)),
          isSemantics(value: expectedValue),
          reason: '$identifier 的强度应为 $expectedValue',
        );
      }
    },
  );

  /// 将编辑器预设区滚到指定语义节点；兼容尚无滚动区语义节点的旧页面。
  static Future<void> scrollEditorCandidatesUntil(
    PatrolIntegrationTester $,
    ProviderContainer container,
    String identifier,
  ) => _withSnapshot(
    $,
    container,
    semanticsIds: [
      SemanticsIds.controllerWaveformEditorCandidatesScroll,
      identifier,
    ],
    details: {'target': identifier},
    operation: () async {
      final semanticScope = $.semanticsId(
        SemanticsIds.controllerWaveformEditorCandidatesScroll,
      );
      Finder scrollable;
      if (semanticScope.evaluate().isNotEmpty) {
        scrollable = find.descendant(
          of: semanticScope,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        );
      } else {
        final presetPanel = find.byType(EditWaveformsPresetPanel);
        await $.waitUntilVisible(presetPanel);
        final scrollView = find.ancestor(
          of: presetPanel,
          matching: find.byType(SingleChildScrollView),
        );
        expect(scrollView, findsOneWidget);
        scrollable = find.descendant(
          of: scrollView,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        );
      }
      expect(scrollable, findsOneWidget);
      await $.scrollUntilSemanticsIdVisible(identifier, scrollable);
    },
  );

  static Future<void> scrollEditorCandidatesToEnd(
    PatrolIntegrationTester $,
    ProviderContainer container,
  ) => scrollEditorCandidatesUntil(
    $,
    container,
    SemanticsIds.controllerWaveformEditorPresetCreate,
  );

  static Future<void> expectPlayingWaveformEditBlocked(
    PatrolIntegrationTester $,
    ProviderContainer container, {
    required int waveformId,
    required String errorText,
  }) => _withSnapshot(
    $,
    container,
    semanticsIds: [
      'controller.waveform.preset.edit.$waveformId',
      SemanticsIds.controllerWaveformEditorPresetCreate,
    ],
    details: {'waveformId': waveformId, 'expectedError': errorText},
    operation: () async {
      await scrollEditorCandidatesToEnd($, container);
      await $.tapById('controller.waveform.preset.edit.$waveformId');
      await $.waitUntilVisible(find.text(errorText));
      await $.tester.pump(const Duration(seconds: 2));
    },
  );

  static Future<T> _withSnapshot<T>(
    PatrolIntegrationTester $,
    ProviderContainer container, {
    required Future<T> Function() operation,
    Iterable<String> semanticsIds = const [],
    Map<String, Object?> details = const {},
  }) async {
    final context = PatrolTestContext.requireFor(container);
    try {
      return await operation();
    } catch (error) {
      throw TestFailure(
        '$error\n${FailureSnapshot.context(context, $, semanticsIds: semanticsIds, details: details)}',
      );
    }
  }
}
