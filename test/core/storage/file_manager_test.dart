import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/file_manager.dart';

import '../../support/test_resources.dart';

void main() {
  group('core.storage.file-manager', () {
    late TestResources resources;

    setUp(() {
      resources = TestResources();
    });

    tearDown(() => resources.dispose());

    test('import-directory.exposes-user-root', () async {
      final root = await resources.temporaryDirectory('omao_file_manager_');
      final imports = Directory('${root.path}${Platform.pathSeparator}imports');
      final manager = FileManager(imports.path);

      expect(manager.getImportDirectory(), imports.path);
    });

    test('cache-size.counts-recursive-files', () async {
      final root = await resources.temporaryDirectory('omao_file_manager_');
      final missing = FileManager(
        '${root.path}${Platform.pathSeparator}missing-imports',
      );
      expect(await missing.getCacheSize(), 0);

      final imports = Directory('${root.path}${Platform.pathSeparator}imports');
      await imports.create(recursive: true);
      await File(
        '${imports.path}${Platform.pathSeparator}top.mp3',
      ).writeAsString('1234');
      final nested = Directory(
        '${imports.path}${Platform.pathSeparator}nested',
      );
      await nested.create(recursive: true);
      await File(
        '${nested.path}${Platform.pathSeparator}subtitle.srt',
      ).writeAsString('123');
      await Directory(
        '${imports.path}${Platform.pathSeparator}empty',
      ).create(recursive: true);

      expect(await FileManager(imports.path).getCacheSize(), 7);
    });
  });
}
