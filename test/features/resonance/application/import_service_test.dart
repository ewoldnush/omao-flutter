import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

void main() {
  late Directory root;
  late Directory importDirectory;
  late ImportService service;

  setUp(() async {
    root = await Directory.current.createTemp('.resonance_import_test_');
    importDirectory = Directory('${root.path}/imports')..createSync();
    service = ImportService(importDirectory: importDirectory.path);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('preview deduplicates the same selected path', () async {
    final source = File('${root.path}/same.mp3')..writeAsStringSync('media');

    final preview = await service.prepareFilesPreview([
      source.path,
      source.path,
    ]);

    expect(preview.selectedMediaItems, hasLength(1));
    expect(preview.selectedMediaItems.single.path, source.path);
  });

  test(
    'confirmation skips media already stored with identical bytes',
    () async {
      final source = File('${root.path}/same.mp3')..writeAsStringSync('media');
      final stored = File('${importDirectory.path}/stored.mp3')
        ..writeAsStringSync('media');
      final preview = ImportPreview(
        sourceType: ImportSourceType.files,
        items: [
          ImportPreviewItem(
            path: source.path,
            name: 'same.mp3',
            type: ImportPreviewItemType.audio,
            selected: true,
            selectable: true,
          ),
        ],
      );

      final outcome = await service.importPreview(
        preview,
        existingMediaPaths: [stored.path],
      );

      expect(outcome.result.succeeded, isEmpty);
      expect(outcome.result.failed, hasLength(1));
      expect(await File(stored.path).readAsString(), 'media');
      expect(
        (await importDirectory.list().toList()).map((entity) => entity.path),
        [stored.path],
      );
    },
  );
}
