import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/file_manager.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/providers/collection_providers.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/collection_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_collection.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/presentation/widgets/collection_action_sheet.dart';
import 'package:omao_app/features/resonance/presentation/widgets/collection_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestResources resources;
  late Directory root;
  late File sourceCover;
  late CollectionService collectionService;
  late AudioCollection collection;
  late _FakeFilePicker filePicker;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    resources = TestResources();
    root = await resources.temporaryDirectory(
      '.collection_cover_widget_',
      parent: Directory.current,
    );
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final repository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(
        importDirectory: '${root.path}/imports',
        userRoot: root.path,
      ),
    );
    collectionService = CollectionService(repository);
    final collectionId = await collectionService.createCollection(
      const AudioCollection(id: 0, title: '待换封面的合集'),
    );
    collection = (await collectionService.getCollection(collectionId))!;
    sourceCover = File('${root.path}/picked/cover.png');
    await sourceCover.parent.create(recursive: true);
    await sourceCover.writeAsString('picked cover');
    filePicker = _FakeFilePicker(() => sourceCover.path);
    FilePicker.platform = filePicker;
  });

  tearDown(() => resources.dispose());

  testWidgets('resonance.collection-cover.import-entry.list-more', (
    tester,
  ) async {
    final container = _container(
      resources,
      collectionService,
      collection,
      root,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: CollectionCard(
              collection: collection,
              onMoreTap:
                  () => CollectionActionSheet.show(
                    tester.element(find.byType(CollectionCard)),
                    collection: collection,
                  ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(
      find.bySemanticsIdentifier(
        'resonance.collection.item.${collection.id}.more',
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsIdentifier('resonance.collection-action.change-cover'),
      findsOneWidget,
    );

    await tester.tap(
      find.bySemanticsIdentifier('resonance.collection-action.change-cover'),
    );
    await tester.pumpAndSettle();
    expect(filePicker.pickCount, 1);
  });
}

ProviderContainer _container(
  TestResources resources,
  CollectionService collectionService,
  AudioCollection collection,
  Directory root,
) {
  final audioPlayer = resources.own(
    _FakeAudioPlayerService(),
    (audioPlayer) => audioPlayer.dispose(),
  );
  return resources.providerContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audioPlayer),
      playlistServiceProvider.overrideWithValue(PlaylistService()),
      collectionServiceProvider.overrideWithValue(collectionService),
      fileManagerProvider.overrideWithValue(
        FileManager('${root.path}/imports'),
      ),
      collectionsProvider.overrideWith((ref) async => [collection]),
      collectionEntriesProvider(
        collection.id,
      ).overrideWith((ref) => Stream.value([])),
    ],
  );
}

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker(this._selectedPath);

  final String Function() _selectedPath;
  var pickCount = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    pickCount++;
    final path = _selectedPath();
    return FilePickerResult([
      PlatformFile(name: 'cover.png', size: 12, path: path),
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAudioPlayerService extends AudioPlayerService {
  @override
  Stream<bool> get playingStream => const Stream.empty();
  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration?> get durationStream => const Stream.empty();
  @override
  Stream<void> get completionStream => const Stream.empty();
  @override
  Stream<Object> get playbackErrorStream => const Stream.empty();
  @override
  Future<void> stop() async {}
  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}
  @override
  Future<void> dispose() async {}
}
