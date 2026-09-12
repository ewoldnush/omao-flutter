import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/models/import_cover_match.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:riverpod/riverpod.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  test(
    'resonance.import.manual-cover-selection-tracks-and-prevents-duplicates',
    () {
      final resources = TestResources();
      final container = resources.providerContainer();
      addTearDown(resources.dispose);
      final notifier = container.read(importProgressNotifierProvider.notifier);
      notifier.state = ImportState(
        status: ImportStatus.coverMatching,
        coverImages: const [
          ImportCoverImageItem(id: 'cover-a', path: '/a.jpg'),
        ],
        importedEntries: const [
          ImportCoverMatchEntry(entryId: 1, title: '音频一'),
          ImportCoverMatchEntry(entryId: 2, title: '音频二'),
        ],
      );

      notifier.openCoverMediaSelection('cover-a');
      notifier.toggleCoverMediaSelection(1);
      notifier.toggleCoverMediaSelection(1);
      expect(notifier.state.selectedEntryIdsForCover('cover-a'), isEmpty);

      notifier.toggleCoverMediaSelection(1);
      notifier.confirmCoverMediaSelection();
      notifier.openCoverMediaSelection('cover-b');
      notifier.toggleCoverMediaSelection(1);
      expect(notifier.state.selectedEntryIdsForCover('cover-b'), isEmpty);
      expect(notifier.state.isEntryClaimedByOtherCover(1, 'cover-b'), isTrue);
    },
  );

  test(
    'resonance.import.manual-cover-confirm-persists-cover-and-cleans-old',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final root = await resources.temporaryDirectory(
        '.manual_cover_test_',
        parent: Directory.current,
      );
      addTearDown(resources.dispose);

      final importDir = Directory('${root.path}/imports');
      await importDir.create(recursive: true);
      final repository = ResonanceRepositoryImpl(
        database.db.resonanceDao,
        MediaPathResolver(importDirectory: importDir.path, userRoot: root.path),
      );
      final oldCover = File('${importDir.path}/old.jpg')
        ..writeAsStringSync('old');
      final sourceCover = File('${root.path}/picked.jpg')
        ..writeAsStringSync('new');
      final entryId = await repository.insertEntry(
        AudioEntry(
          id: 0,
          title: '待匹配音频',
          filePath: '${root.path}/audio.wav',
          coverPath: oldCover.path,
        ),
      );
      final importService = ImportService(importDirectory: importDir.path);
      final container = resources.providerContainer(
        overrides: [
          resonanceRepositoryProvider.overrideWithValue(repository),
          importServiceProvider.overrideWith((ref) async => importService),
        ],
      );
      final notifier = container.read(importProgressNotifierProvider.notifier);
      notifier.state = ImportState(
        status: ImportStatus.coverMatching,
        coverImages: [
          ImportCoverImageItem(id: sourceCover.path, path: sourceCover.path),
        ],
        importedEntries: [
          ImportCoverMatchEntry(entryId: entryId, title: '待匹配音频'),
        ],
        coverMatchDraft: {
          sourceCover.path: {entryId},
        },
      );

      await notifier.confirmCoverMatching();

      final updated = await repository.getEntry(entryId);
      expect(updated?.coverPath, isNot(oldCover.path));
      expect(await File(updated!.coverPath!).readAsString(), 'new');
      expect(await oldCover.exists(), isFalse);
      expect(await sourceCover.exists(), isTrue);
    },
  );
}
