import 'dart:async';
import 'dart:ui' show SemanticsFlag;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/providers/collection_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_collection.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/presentation/widgets/audio_entry_action_sheet.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  testWidgets(
    'resonance.collection-picker.all-entry-existing-membership-disabled',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final resources = TestResources();
      addTearDown(resources.dispose);
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final repository = ResonanceRepositoryImpl(
        database.db.resonanceDao,
        MediaPathResolver(importDirectory: '/test/imports', userRoot: '/test'),
      );
      final entryId = await repository.insertEntry(
        const AudioEntry(id: 0, title: '全部页条目', filePath: 'entry.mp3'),
      );
      final addedCollectionId = await repository.createCollection(
        const AudioCollection(id: 0, title: '已添加的合集'),
      );
      final availableCollectionId = await repository.createCollection(
        const AudioCollection(id: 0, title: '可添加的合集'),
      );
      await repository.addEntryToCollection(entryId, addedCollectionId);
      final collections = await repository.getAllCollections();
      final entry = (await repository.getEntry(entryId))!;
      final container = resources.providerContainer(
        overrides: [
          resonanceRepositoryProvider.overrideWithValue(repository),
          collectionsProvider.overrideWith((ref) async => collections),
        ],
      );
      final semantics = tester.ensureSemantics();
      late BuildContext context;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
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

      unawaited(AudioEntryActionSheet.show(context, entry: entry));
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('resonance.audio.action.add-to-collection'),
      );
      await tester.pumpAndSettle();

      final addedFinder = find.bySemanticsIdentifier(
        'resonance.collection-picker.item.$addedCollectionId',
      );
      final availableFinder = find.bySemanticsIdentifier(
        'resonance.collection-picker.item.$availableCollectionId',
      );
      expect(addedFinder, findsOneWidget);
      expect(availableFinder, findsOneWidget);

      final addedNode = tester.getSemantics(addedFinder);
      expect(addedNode.hasFlag(SemanticsFlag.isEnabled), isFalse);
      expect(addedNode.label, contains('已添加'));

      final availableNode = tester.getSemantics(availableFinder);
      expect(availableNode.hasFlag(SemanticsFlag.isEnabled), isTrue);
      await tester.tap(availableFinder);
      await tester.pump();
      expect(
        tester
            .getSemantics(
              find.bySemanticsIdentifier('resonance.collection-picker.done'),
            )
            .hasFlag(SemanticsFlag.isEnabled),
        isTrue,
      );
      semantics.dispose();
    },
  );
}
