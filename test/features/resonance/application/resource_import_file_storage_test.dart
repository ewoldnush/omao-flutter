import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/resource_import_file_storage.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.current.createTemp('.resource_import_storage_test_');
  });

  tearDown(() => root.delete(recursive: true));

  test(
    'resonance.import.resource-storage.isolated-by-entry-and-type',
    () async {
      final storage = ResourceImportFileStorage();
      final sameName = PlatformFile(
        name: '同名字幕.lrc',
        size: 11,
        bytes: Uint8List.fromList(<int>[
          91,
          48,
          48,
          58,
          48,
          49,
          46,
          48,
          48,
          93,
        ]),
      );

      final firstSubtitle = await storage.copyToEntryDirectory(
        importDirectory: root.path,
        entryId: 1,
        resourceType: 'subtitle',
        file: sameName,
      );
      final secondSubtitle = await storage.copyToEntryDirectory(
        importDirectory: root.path,
        entryId: 2,
        resourceType: 'subtitle',
        file: sameName,
      );
      final script = await storage.copyToEntryDirectory(
        importDirectory: root.path,
        entryId: 1,
        resourceType: 'script',
        file: sameName,
      );

      expect(
        firstSubtitle,
        startsWith(p.join(root.path, 'entries', '1', 'subtitle')),
      );
      expect(
        secondSubtitle,
        startsWith(p.join(root.path, 'entries', '2', 'subtitle')),
      );
      expect(script, startsWith(p.join(root.path, 'entries', '1', 'script')));
      expect(firstSubtitle, isNot(secondSubtitle));
      expect(firstSubtitle, isNot(script));
      expect(
        await File(firstSubtitle).readAsBytes(),
        orderedEquals(sameName.bytes!),
      );
    },
  );

  test('resonance.import.resource-storage.moves-staged-resource', () async {
    final storage = ResourceImportFileStorage();
    final staged = File(p.join(root.path, '同名字幕.lrc'));
    await staged.writeAsString('[00:01.00]歌词');

    final destination = await storage.moveFileToEntryDirectory(
      importDirectory: root.path,
      entryId: 3,
      resourceType: 'subtitle',
      sourcePath: staged.path,
    );

    expect(staged.exists(), completion(isFalse));
    expect(
      destination,
      startsWith(p.join(root.path, 'entries', '3', 'subtitle')),
    );
    expect(await File(destination).readAsString(), '[00:01.00]歌词');
  });
}
