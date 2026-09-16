import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

import '../../../support/test_resources.dart';

void main() {
  test('resonance.import.zip.preview-lists-and-classifies-entries', () async {
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('zip_preview_');
    final archive =
        Archive()
          ..addFile(ArchiveFile('nested/song.mp3', 1, [1]))
          ..addFile(ArchiveFile('nested/song.srt', 1, [1]))
          ..addFile(ArchiveFile('nested/song.jpg', 1, [1]))
          ..addFile(ArchiveFile('nested/song.txt', 1, [1]))
          ..addFile(ArchiveFile('nested/song.json', 1, [1]))
          ..addFile(ArchiveFile('nested/notes.docx', 1, [1]))
          ..addFile(ArchiveFile('.hidden.mp3', 1, [1]));
    final zip = await _writeZip(directory, archive);
    final service = ImportService(importDirectory: '${directory.path}/imports');

    final preview = await service.prepareZipPreview(zip.path);
    final items = {for (final item in preview.items) item.path: item};

    expect(preview.sourceType, ImportSourceType.zip);
    expect(items.keys, isNot(contains('.hidden.mp3')));
    expect(items['nested/song.mp3']!.type, ImportPreviewItemType.audio);
    expect(items['nested/song.srt']!.type, ImportPreviewItemType.subtitle);
    expect(items['nested/song.jpg']!.type, ImportPreviewItemType.cover);
    expect(items['nested/song.txt']!.type, ImportPreviewItemType.script);
    expect(items['nested/song.json']!.type, ImportPreviewItemType.signal);
    expect(items['nested/notes.docx']!.selectable, isFalse);
    expect(items['nested/song.srt']!.matchedTo, 'song.mp3');
    expect(await Directory('${directory.path}/imports').exists(), isFalse);
  });
}

Future<File> _writeZip(Directory directory, Archive archive) async {
  final file = File('${directory.path}/fixture.zip');
  await file.writeAsBytes(ZipEncoder().encode(archive)!);
  return file;
}
