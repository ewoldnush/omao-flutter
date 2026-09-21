import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/import_temp_artifacts.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:omao_app/features/resonance/application/services/zip_password_verifier.dart';

import '../../../support/test_resources.dart';

void main() {
  test(
    'resonance.import.zip.encryption.detects-password-requirement',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_password_');
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
      );
      final zip = await _encryptedZip(directory, 'secret');

      final preview = await service.prepareZipPreview(zip.path);

      expect(preview.requiresZipPassword, isTrue);
      expect(preview.items.single.name, 'song.mp3');
      expect(await Directory('${directory.path}/imports').exists(), isFalse);
    },
  );

  test(
    'resonance.import.zip.encryption.preview-does-not-verify-password',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_password_');
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
      );
      final zip = await _encryptedZip(directory, 'secret');

      final preview = await service.prepareZipPreview(zip.path);

      expect(preview.requiresZipPassword, isTrue);
      expect(preview.items.single.name, 'song.mp3');
    },
  );

  test(
    'resonance.import.zip.password-precheck.accepts-and-rejects-aes',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_password_');
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
      );
      final preview = await service.prepareZipPreview(
        (await _encryptedZip(directory, 'secret')).path,
      );

      expect(
        (await service.precheckZipPassword(
          preview: preview,
          password: 'wrong',
        )).status,
        ZipPasswordCheckStatus.rejected,
      );
      expect(
        (await service.precheckZipPassword(
          preview: preview,
          password: 'secret',
        )).status,
        ZipPasswordCheckStatus.accepted,
      );
    },
  );

  test(
    'resonance.import.zip.password-precheck.leaves-extraction-artifacts-untouched',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_password_');
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
      );
      final preview = await service.prepareZipPreview(
        (await _encryptedZip(directory, 'secret')).path,
      );
      final before = await _zipTempDirectories();

      await service.precheckZipPassword(preview: preview, password: 'secret');

      expect(await _zipTempDirectories(), before);
      expect(await Directory('${directory.path}/imports').exists(), isFalse);
    },
  );

  test(
    'resonance.import.zip.password-aes.imports-with-correct-password',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_password_');
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
        mediaDurationResolver: (_) async => 1,
      );
      final preview = await service.prepareZipPreview(
        (await _encryptedZip(directory, 'secret')).path,
      );

      final outcome = await service.importPreview(preview, password: 'secret');

      expect(outcome.result.failed, isEmpty);
      expect(outcome.result.succeeded, hasLength(1));
      expect(
        await File(outcome.result.succeeded.single.filePath).exists(),
        isTrue,
      );
    },
  );

  test(
    'resonance.import.zip.password-aes.streams-large-entry-without-artifacts',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_password_');
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
        mediaDurationResolver: (_) async => 1,
      );
      var state = 0x6d2b79f5;
      final payload = List<int>.generate(2 * 1024 * 1024, (_) {
        state = (state * 1664525 + 1013904223) & 0xffffffff;
        return state >> 24;
      });
      final preview = await service.prepareZipPreview(
        (await _encryptedZip(directory, 'secret', payload: payload)).path,
      );

      final outcome = await service.importPreview(preview, password: 'secret');

      expect(outcome.result.failed, isEmpty);
      final imported = File(outcome.result.succeeded.single.filePath);
      expect(await imported.length(), payload.length);
      expect(await imported.readAsBytes(), payload);
      final compressedArtifacts = <FileSystemEntity>[];
      await for (final entity in Directory(outcome.zipExtractedDir!).list()) {
        if (entity.path.endsWith('.compressed'))
          compressedArtifacts.add(entity);
      }
      expect(compressedArtifacts, isEmpty);
    },
  );

  test(
    'resonance.import.zip.password-zipcrypto.imports-with-correct-password',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_password_');
      final source = File('${directory.path}/song.mp3');
      await source.writeAsBytes(
        List<int>.generate(128 * 1024, (index) => index & 0xff),
      );
      final created = await Process.run('zip', [
        '-j',
        '-P',
        'secret',
        'zipcrypto.zip',
        source.path,
      ], workingDirectory: directory.path);
      expect(created.exitCode, 0, reason: created.stderr.toString());
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
        mediaDurationResolver: (_) async => 1,
      );
      final preview = await service.prepareZipPreview(
        '${directory.path}/zipcrypto.zip',
      );

      final outcome = await service.importPreview(preview, password: 'secret');

      expect(outcome.result.failed, isEmpty);
      expect(outcome.result.succeeded, hasLength(1));
    },
  );
}

Future<Set<String>> _zipTempDirectories() async {
  final directories = <String>{};
  await for (final entity in Directory.systemTemp.list()) {
    if (entity is Directory &&
        entity.path
            .split(Platform.pathSeparator)
            .last
            .startsWith(ImportTempArtifacts.zipExtractPrefix)) {
      directories.add(entity.path);
    }
  }
  return directories;
}

Future<File> _encryptedZip(
  Directory directory,
  String password, {
  List<int> payload = const [1, 2, 3],
}) async {
  final archive =
      Archive()..addFile(ArchiveFile('song.mp3', payload.length, payload));
  final file = File('${directory.path}/encrypted.zip');
  await file.writeAsBytes(ZipEncoder(password: password).encode(archive)!);
  return file;
}
