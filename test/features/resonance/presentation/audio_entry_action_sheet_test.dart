import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/presentation/widgets/audio_entry_action_sheet.dart';

void main() {
  testWidgets(
    'resonance.resource-import.cover-entry.all: all-entry more exposes cover import',
    (tester) async {
      final context = await _pumpHost(tester);

      unawaited(AudioEntryActionSheet.show(context, entry: _entry));
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.audio.action.import-resource'),
      );
      await tester.pumpAndSettle();

      expect(
        find.bySemanticsIdentifier('resonance.import.resource.cover'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'resonance.resource-import.cover-entry.collection: collection-entry more exposes cover import',
    (tester) async {
      final context = await _pumpHost(tester);

      unawaited(
        AudioEntryActionSheet.show(context, entry: _entry, collectionId: 7),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.audio.action.import-resource'),
      );
      await tester.pumpAndSettle();

      expect(
        find.bySemanticsIdentifier('resonance.import.resource.cover'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'resonance.resource-import.subtitle-script-entry.all: all-entry more exposes subtitle and script import',
    (tester) async {
      final context = await _pumpHost(tester);

      unawaited(AudioEntryActionSheet.show(context, entry: _entry));
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.audio.action.import-resource'),
      );
      await tester.pumpAndSettle();

      _expectSubtitleAndScriptEntries();
    },
  );

  testWidgets(
    'resonance.resource-import.subtitle-script-entry.collection: collection-entry more exposes subtitle and script import',
    (tester) async {
      final context = await _pumpHost(tester);

      unawaited(
        AudioEntryActionSheet.show(context, entry: _entry, collectionId: 7),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.audio.action.import-resource'),
      );
      await tester.pumpAndSettle();

      _expectSubtitleAndScriptEntries();
    },
  );
}

Future<BuildContext> _pumpHost(WidgetTester tester) async {
  late BuildContext context;
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (buildContext) {
              context = buildContext;
              return const SizedBox();
            },
          ),
        ),
      ),
    ),
  );
  return context;
}

void _expectSubtitleAndScriptEntries() {
  expect(
    find.bySemanticsIdentifier('resonance.import.resource.subtitle'),
    findsOneWidget,
  );
  expect(
    find.bySemanticsIdentifier('resonance.import.resource.script'),
    findsOneWidget,
  );
}

const _entry = AudioEntry(id: 1, title: '资源导入测试', filePath: 'test.mp3');
