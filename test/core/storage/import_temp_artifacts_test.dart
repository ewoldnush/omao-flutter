import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/import_temp_artifacts.dart';
import 'package:path/path.dart' as p;

void main() {
  group('core.storage.import-temp', () {
    test('managed-directory.matches-only-owned', () {
      expect(
        ImportTempArtifacts.isStartupTempDirectoryTarget(
          p.join('/tmp', 'omao_zip_abc'),
        ),
        isTrue,
      );
      expect(
        ImportTempArtifacts.isStartupTempDirectoryTarget(
          p.join('/tmp', 'omao_cover_staging_abc'),
        ),
        isTrue,
      );
      expect(
        ImportTempArtifacts.isStartupTempDirectoryTarget(
          p.join('/data', 'users', '8', 'imports', 'omao_zip_song'),
        ),
        isTrue,
      );
      expect(
        ImportTempArtifacts.isStartupTempDirectoryTarget(
          p.join('/data', 'users', '8', 'imports', 'music'),
        ),
        isFalse,
      );
    });

    test('export-zip.matches-owned-name-only', () {
      expect(
        ImportTempArtifacts.isStartupExportZipTarget('/tmp/omao_export.zip'),
        isTrue,
      );
      expect(
        ImportTempArtifacts.isStartupExportZipTarget('/tmp/omao_export.mp3'),
        isFalse,
      );
      expect(
        ImportTempArtifacts.isStartupExportZipTarget('/tmp/backup.zip'),
        isFalse,
      );
    });

    test('cached-archive.identifies-temp-zip-without-matching-media', () {
      final tempZip = p.join(Directory.systemTemp.path, 'omao_input.zip');

      expect(ImportTempArtifacts.isDeletableCachedArchive(tempZip), isTrue);
      expect(
        ImportTempArtifacts.isDeletableCachedArchive(
          p.join('/data', 'users', '8', 'imports', 'music.zip'),
        ),
        isFalse,
      );
      expect(
        ImportTempArtifacts.isDeletableCachedArchive('/tmp/music.mp3'),
        isFalse,
      );
    });
  });
}
