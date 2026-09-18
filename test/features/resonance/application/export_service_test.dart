import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/export_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_collection.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';
import 'package:omao_app/features/resonance/domain/repositories/resonance_repository.dart';

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  String? selectedPath;
  late TestResources resources;

  setUp(() async {
    resources = TestResources();
    tempDirectory = await resources.temporaryDirectory('omao_export_test_');
    selectedPath = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        if (call.method == 'getTemporaryDirectory') return tempDirectory.path;
        return null;
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('miguelruivo.flutter.plugins.filepicker'),
      (call) async {
        if (call.method == 'saveFile') return selectedPath;
        return null;
      },
    );
    FilePicker.platform = _FakeFilePicker(() => selectedPath);
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('miguelruivo.flutter.plugins.filepicker'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.omao/media_store'),
      null,
    );
    await resources.dispose();
  });

  group('resonance.export-all', () {
    test('rejects-an-empty-library', () async {
      final service = ExportService(_FakeResonanceRepository());

      expect(
        service.exportAll(),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('没有可导出的音频'),
          ),
        ),
      );
    });

    test(
      'stops-before-packing-when-cancelled-during-entry-collection',
      () async {
        final media = await _write(tempDirectory, 'source.mp3', 'audio');
        final token = ExportCancelToken();
        final progress = <(int, int)>[];
        final service = ExportService(
          _FakeResonanceRepository(entries: [_entry(media.path)]),
        );

        final result = await service.exportAll(
          cancelToken: token,
          onProgress: (current, total) {
            progress.add((current, total));
            token.cancel();
          },
        );

        expect(result, isNull);
        expect(token.isCancelled, isTrue);
        expect(progress, [(0, 1)]);
        expect(
          await tempDirectory
              .list()
              .where((entity) => entity.path.endsWith('.zip'))
              .isEmpty,
          isTrue,
        );
      },
    );

    test('packages-media-and-companion-files-with-sanitized-names', () async {
      final media = await _write(tempDirectory, 'source.mp3', 'audio');
      final cover = await _write(tempDirectory, 'cover.png', 'cover');
      final subtitle = await _write(tempDirectory, 'subtitle.srt', 'subtitle');
      final script = await _write(tempDirectory, 'script.txt', 'script');
      selectedPath = '${tempDirectory.path}/chosen_export.zip';
      final progress = <(int, int)>[];
      final service = ExportService(
        _FakeResonanceRepository(
          entries: [_entry(media.path, coverPath: cover.path)],
          subtitles: [
            SubtitleRef(
              id: 1,
              entryId: 1,
              language: 'zh-CN',
              filePath: subtitle.path,
            ),
          ],
          scriptPath: script.path,
        ),
      );

      final exportedPath = await service.exportAll(
        onProgress: (current, total) => progress.add((current, total)),
      );

      expect(exportedPath, selectedPath);
      final archive = ZipDecoder().decodeBytes(
        await File(exportedPath!).readAsBytes(),
      );
      expect(
        archive.files.map((file) => file.name),
        unorderedEquals([
          'My_Song/My_Song.mp3',
          'My_Song/My_Song.png',
          'My_Song/My_Song.zh-cn.srt',
          'My_Song/My_Song.txt',
        ]),
      );
      expect(progress, [(0, 1), (1, 1)]);
    });

    test(
      'core.platform.media-store.export.serializes-success-empty-and-platform-error',
      () async {
        final media = await _write(tempDirectory, 'source.mp3', 'audio');
        final calls = <MethodCall>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel('com.omao/media_store'),
          (call) async {
            calls.add(call);
            return 'content://downloads/omao.zip';
          },
        );
        final service = ExportService(
          _FakeResonanceRepository(entries: [_entry(media.path)]),
          isAndroid: () => true,
          isIOS: () => false,
        );

        expect(await service.exportAll(), 'content://downloads/omao.zip');
        expect(calls.single.method, 'saveToDownloads');
        final arguments = calls.single.arguments as Map;
        expect(arguments['fileName'], 'omao_export.zip');
        expect(arguments['mimeType'], 'application/zip');
        expect((arguments['sourcePath'] as String).endsWith('.zip'), isTrue);

        messenger.setMockMethodCallHandler(
          const MethodChannel('com.omao/media_store'),
          (_) async => null,
        );
        expect(await service.exportAll(), isNull);

        messenger.setMockMethodCallHandler(
          const MethodChannel('com.omao/media_store'),
          (_) async => throw PlatformException(code: 'OTHER'),
        );
        await expectLater(
          service.exportAll(),
          throwsA(isA<PlatformException>()),
        );
      },
    );

    test('core.platform.media-store.export.missing-plugin-degrades', () async {
      final media = await _write(tempDirectory, 'source.mp3', 'audio');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.omao/media_store'),
            (_) async => throw MissingPluginException(),
          );
      final service = ExportService(
        _FakeResonanceRepository(entries: [_entry(media.path)]),
        isAndroid: () => true,
        isIOS: () => false,
      );

      await expectLater(
        service.exportAll(),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('当前设备暂不支持保存到下载目录'),
          ),
        ),
      );
    });
  });
}

AudioEntry _entry(String mediaPath, {String? coverPath}) {
  return AudioEntry(
    id: 1,
    title: ' My/Song.mp3 ',
    filePath: mediaPath,
    coverPath: coverPath,
  );
}

Future<File> _write(
  Directory directory,
  String fileName,
  String contents,
) async {
  final file = File('${directory.path}/$fileName');
  await file.writeAsString(contents);
  return file;
}

class _FakeResonanceRepository implements ResonanceRepository {
  _FakeResonanceRepository({
    this.entries = const [],
    this.subtitles = const [],
    this.scriptPath,
  });

  final List<AudioEntry> entries;
  final List<SubtitleRef> subtitles;
  final String? scriptPath;

  @override
  Future<void> addEntriesToCollection(
    List<int> entryIds,
    int collectionId,
  ) async {}

  @override
  Future<void> addEntryToCollection(int entryId, int collectionId) async {}

  @override
  Future<int> createCollection(AudioCollection collection) async => 0;

  @override
  Future<void> deleteCollection(int id) async {}

  @override
  Future<void> deleteEntries(List<int> ids) async {}

  @override
  Future<void> deleteEntriesCompletely(List<int> ids) async {}

  @override
  Future<void> deleteEntry(int id) async {}

  @override
  Future<void> deleteEntryCompletely(int id) async {}

  @override
  Future<void> deleteScriptFilesForEntry(int entryId) async {}

  @override
  Future<void> deleteSignalFilesForEntry(int entryId) async {}

  @override
  Future<void> deleteSubtitlesForEntry(int entryId) async {}

  @override
  Future<void> deleteSubtitlesForEntryLanguage(
    int entryId,
    String language,
  ) async {}

  @override
  Future<List<AudioCollection>> getAllCollections() async => const [];

  @override
  Future<List<AudioEntry>> getAllEntries() async => entries;

  @override
  Future<List<String>> getAllCollectionTitles() async => const [];

  @override
  Future<List<String>> getAllEntryTitles() async => const [];

  @override
  Future<AudioCollection?> getCollection(int id) async => null;

  @override
  Future<AudioEntry?> getEntry(int id) async => null;

  @override
  Future<Set<int>> getCollectionIdsContainingAllEntries(
    List<int> entryIds,
  ) async => const {};

  @override
  Future<List<AudioEntry>> getEntriesForCollection(int collectionId) async =>
      const [];

  @override
  Future<String?> getScriptFilePathForEntry(int entryId) async => scriptPath;

  @override
  Future<String?> getSignalFilePathForEntry(int entryId) async => null;

  @override
  Future<List<SubtitleRef>> getSubtitlesForEntry(int entryId) async =>
      subtitles;

  @override
  Future<int> insertEntry(AudioEntry entry) async => 0;

  @override
  Future<void> insertEntries(List<AudioEntry> entries) async {}

  @override
  Future<void> insertScriptFile(int entryId, String filePath) async {}

  @override
  Future<void> insertSignalFile(int entryId, String filePath) async {}

  @override
  Future<int> insertSubtitle(SubtitleRef subtitle) async => 0;

  @override
  Future<void> removeEntryFromCollection(int entryId, int collectionId) async {}

  @override
  Future<void> reorderEntriesInCollection(
    int collectionId,
    List<int> entryIds,
  ) async {}

  @override
  Future<void> updateCollection(AudioCollection collection) async {}

  @override
  Future<void> updateEntry(AudioEntry entry) async {}

  @override
  Stream<List<AudioCollection>> watchCollections() => Stream.value(const []);

  @override
  Stream<List<AudioEntry>> watchAllEntries() => Stream.value(const []);

  @override
  Stream<List<AudioEntry>> watchEntriesForCollection(int collectionId) =>
      Stream.value(const []);
}

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker(this._selectedPath);

  final String? Function() _selectedPath;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => _selectedPath();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    return super.noSuchMethod(invocation);
  }
}
