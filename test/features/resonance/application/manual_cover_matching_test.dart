import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/models/import_cover_match.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'resonance.import.manual-cover-selection-tracks-and-prevents-duplicates',
    () {
      final resources = TestResources();
      final container = resources.providerContainer();
      addTearDown(resources.dispose);
      final notifier = container.read(importProgressNotifierProvider.notifier);
      notifier.state = const ImportState(
        status: ImportStatus.coverMatching,
        coverImages: [ImportCoverImageItem(id: 'cover-a', path: '/a.jpg')],
        importedEntries: [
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
  test('resonance.import.manual-cover.auto-refreshes-entry-list', () async {
    final harness = await _CoverMatchHarness.create();
    addTearDown(harness.dispose);
    final subscription = harness.container.listen(
      audioEntriesProvider,
      (_, _) {},
    );
    addTearDown(subscription.close);

    final before = await harness.container.read(audioEntriesProvider.future);
    expect(before.single.coverPath, harness.oldCover.path);

    await harness.confirm();

    final after = await harness.container.read(audioEntriesProvider.future);
    expect(after.single.coverPath, isNot(harness.oldCover.path));
    expect(await File(after.single.coverPath!).readAsBytes(), isNotEmpty);
  });

  test('resonance.import.manual-cover.auto-refreshes-mini-player', () async {
    final harness = await _CoverMatchHarness.create();
    addTearDown(harness.dispose);
    harness.player.setCurrentEntry(harness.entry);
    expect(
      harness.container
          .read(playerStateNotifierProvider)
          .currentEntry
          ?.coverPath,
      harness.oldCover.path,
    );

    await harness.confirm();

    final updated = await harness.repository.getEntry(harness.entry.id);
    expect(
      harness.container
          .read(playerStateNotifierProvider)
          .currentEntry
          ?.coverPath,
      updated!.coverPath,
    );
  });
}

class _CoverMatchHarness {
  _CoverMatchHarness({
    required this.resources,
    required this.repository,
    required this.container,
    required this.entry,
    required this.oldCover,
    required this.player,
  });

  final TestResources resources;
  final ResonanceRepositoryImpl repository;
  final ProviderContainer container;
  final AudioEntry entry;
  final File oldCover;
  final _CoverRefreshPlayerNotifier player;

  static Future<_CoverMatchHarness> create() async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final root = await resources.temporaryDirectory(
      '.manual_cover_refresh_test_',
      parent: Directory.current,
    );
    final importDir = Directory('${root.path}/imports');
    await importDir.create(recursive: true);
    final repository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(importDirectory: importDir.path, userRoot: root.path),
    );
    final oldCover = File('${importDir.path}/old.png');
    await oldCover.writeAsBytes(_png);
    final sourceCover = File('${root.path}/picked.png');
    await sourceCover.writeAsBytes(_png);
    final entryId = await repository.insertEntry(
      AudioEntry(
        id: 0,
        title: '自动刷新封面',
        filePath: '${root.path}/audio.wav',
        coverPath: oldCover.path,
      ),
    );
    final entry = (await repository.getEntry(entryId))!;
    final container = resources.providerContainer(
      overrides: [
        resonanceRepositoryProvider.overrideWithValue(repository),
        importServiceProvider.overrideWith(
          (ref) async => ImportService(importDirectory: importDir.path),
        ),
        playerStateNotifierProvider.overrideWith(
          _CoverRefreshPlayerNotifier.new,
        ),
      ],
    );
    final player =
        container.read(playerStateNotifierProvider.notifier)
            as _CoverRefreshPlayerNotifier;
    final notifier = container.read(importProgressNotifierProvider.notifier);
    notifier.state = ImportState(
      status: ImportStatus.coverMatching,
      coverImages: [
        ImportCoverImageItem(id: sourceCover.path, path: sourceCover.path),
      ],
      importedEntries: [
        ImportCoverMatchEntry(entryId: entryId, title: entry.title),
      ],
      coverMatchDraft: {
        sourceCover.path: {entryId},
      },
    );
    return _CoverMatchHarness(
      resources: resources,
      repository: repository,
      container: container,
      entry: entry,
      oldCover: oldCover,
      player: player,
    );
  }

  Future<void> confirm() =>
      container
          .read(importProgressNotifierProvider.notifier)
          .confirmCoverMatching();

  Future<void> dispose() => resources.dispose();
}

class _CoverRefreshPlayerNotifier extends PlayerStateNotifier {
  @override
  PlayerState build() => const PlayerState();

  void setCurrentEntry(AudioEntry entry) {
    state = state.copyWith(currentEntry: entry);
  }

  @override
  Future<void> refreshCurrentEntry([AudioEntry? updatedEntry]) async {
    if (updatedEntry != null && state.currentEntry?.id == updatedEntry.id) {
      state = state.copyWith(currentEntry: updatedEntry);
    }
  }
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL6KwAAAABJRU5ErkJggg==',
);
