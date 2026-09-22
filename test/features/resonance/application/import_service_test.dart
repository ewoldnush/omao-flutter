import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/media_extraction_bridge.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

import '../../../support/test_resources.dart';

void main() {
  late Directory files;
  late ImportService service;
  late TestResources resources;

  setUp(() async {
    resources = TestResources();
    files = await resources.temporaryDirectory('.import_service_test_');
    service = ImportService(importDirectory: '${files.path}/imports');
  });

  tearDown(() => resources.dispose());

  test('resonance.import.preview-classifies-files', () async {
    final paths = [
      await _file(files, '夜行.mp3'),
      await _file(files, '夜行.srt'),
      await _file(files, '夜行.jpg'),
      await _file(files, '夜行.txt'),
      await _file(files, '夜行.json'),
      await _file(files, 'notes.docx'),
    ];

    final preview = await service.prepareFilesPreview(paths);
    final items = {for (final item in preview.items) item.name: item};

    expect(preview.sourceType, ImportSourceType.files);
    expect(items['夜行.mp3']!.type, ImportPreviewItemType.audio);
    expect(items['夜行.srt']!.type, ImportPreviewItemType.subtitle);
    expect(items['夜行.jpg']!.type, ImportPreviewItemType.cover);
    expect(items['夜行.txt']!.type, ImportPreviewItemType.script);
    expect(items['夜行.json']!.type, ImportPreviewItemType.signal);
    expect(items['notes.docx']!.type, ImportPreviewItemType.unsupported);
    expect(items['notes.docx']!.selectable, isFalse);
    expect(items['夜行.srt']!.matchedTo, '夜行.mp3');
    expect(items['夜行.jpg']!.matchedTo, '夜行.mp3');
    expect(preview.selectedMediaCount, 1);
  });

  test('resonance.import.preview-rejects-mixed-directory', () async {
    final other = await Directory('${files.path}/other').create();
    final first = await _file(files, 'first.mp3');
    final second = await _file(other, 'second.mp3');

    await expectLater(
      service.prepareFilesPreview([first, second]),
      throwsA(isA<Exception>()),
    );
  });

  test('resonance.import.preview.rejects-duplicate-basename', () async {
    final other = await Directory('${files.path}/other').create();
    final first = await _file(files, '同名.mp3');
    final second = await _file(other, '同名.mp3');

    await expectLater(
      service.prepareFilesPreview([first, second]),
      throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('同一级目录'),
        ),
      ),
    );
  });

  test('resonance.import.manual-cover.files-enters-matching-phase', () async {
    final media = await _file(files, '文件.mp3');
    final cover = await _file(files, '文件.jpg');

    final preview = await service.prepareFilesPreview([media, cover]);
    final coverItem = preview.items.firstWhere(
      (item) => item.type == ImportPreviewItemType.cover,
    );

    expect(preview.sourceType, ImportSourceType.files);
    expect(coverItem.matchedTo, '文件.mp3');
    expect(coverItem.selectable, isTrue);
  });

  test('resonance.import.manual-cover.zip-enters-matching-phase', () async {
    final archive =
        Archive()
          ..addFile(ArchiveFile('文件.mp3', 1, [0]))
          ..addFile(ArchiveFile('文件.jpg', 1, [1]));
    final zipPath = '${files.path}/resources.zip';
    await File(zipPath).writeAsBytes(ZipEncoder().encode(archive)!);

    final preview = await service.prepareZipPreview(zipPath);
    final coverItem = preview.items.firstWhere(
      (item) => item.type == ImportPreviewItemType.cover,
    );

    expect(preview.sourceType, ImportSourceType.zip);
    expect(coverItem.matchedTo, '文件.mp3');
    expect(coverItem.selectable, isTrue);
  });

  test(
    'resonance.import.cancellation.video-cleans-after-native-extraction-returns',
    () async {
      final bridge = _ControlledMediaExtractionBridge();
      service = ImportService(
        importDirectory: '${files.path}/imports',
        mediaExtractionBridge: bridge,
        mediaDurationResolver: (_) async => 1,
      );
      final video = await _file(files, 'slow.mp4');
      final cancellation = ImportCancellationToken();
      final importing = service.importPreview(
        await service.prepareFilesPreview([video]),
        cancellationToken: cancellation,
      );

      await bridge.started.future;
      cancellation.cancel();
      bridge.finish();

      await expectLater(importing, throwsA(isA<ImportCancelledException>()));
      final imports = Directory('${files.path}/imports');
      expect(
        await imports.exists() ? await imports.list().toList() : const [],
        isEmpty,
      );
    },
  );
}

class _ControlledMediaExtractionBridge extends MediaExtractionBridge {
  _ControlledMediaExtractionBridge() : super(isMobile: () => true);

  final started = Completer<void>();
  final _completed = Completer<void>();

  @override
  Future<String> extractAudio({
    required String inputPath,
    required String outputPath,
  }) async {
    started.complete();
    await _completed.future;
    await File(outputPath).writeAsBytes(const [0, 1, 2, 3]);
    return outputPath;
  }

  void finish() => _completed.complete();
}

Future<String> _file(Directory directory, String name) async {
  final file = File('${directory.path}/$name');
  await file.writeAsString('fixture');
  return file.path;
}
