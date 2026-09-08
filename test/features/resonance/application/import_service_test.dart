import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

void main() {
  late Directory files;
  late ImportService service;

  setUp(() async {
    files = await Directory.systemTemp.createTemp('.import_service_test_');
    service = ImportService(importDirectory: '${files.path}/imports');
  });

  tearDown(() async {
    if (await files.exists()) await files.delete(recursive: true);
  });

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
}

Future<String> _file(Directory directory, String name) async {
  final file = File('${directory.path}/$name');
  await file.writeAsString('fixture');
  return file.path;
}
