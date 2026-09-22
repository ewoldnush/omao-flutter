import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/import_temp_artifacts.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:path/path.dart' as p;

import '../../../support/test_resources.dart';

void main() {
  test(
    'resonance.import.zip.extracts-selected-media-and-matched-resources',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_import_');
      final archive =
          Archive()
            ..addFile(ArchiveFile('chosen.mp3', 3, [1, 2, 3]))
            ..addFile(ArchiveFile('chosen.srt', 3, [4, 5, 6]))
            ..addFile(ArchiveFile('chosen.jpg', 3, [7, 8, 9]))
            ..addFile(ArchiveFile('chosen.txt', 3, [1, 2, 3]))
            ..addFile(ArchiveFile('skipped.mp3', 3, [1, 2, 3]))
            ..addFile(ArchiveFile('skipped.srt', 3, [4, 5, 6]));
      final zip = File('${directory.path}/fixture.zip');
      await zip.writeAsBytes(ZipEncoder().encode(archive));
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
        mediaDurationResolver: (_) async => 1234,
      );
      final preview = await service.prepareZipPreview(zip.path);
      final selected = preview.copyWith(
        items:
            preview.items
                .map(
                  (item) => item.copyWith(selected: item.name == 'chosen.mp3'),
                )
                .toList(),
      );

      final outcome = await service.importPreview(selected);

      expect(outcome.result.failed, isEmpty);
      final item = outcome.result.succeeded.single;
      expect(item.title, 'chosen');
      expect(item.durationMs, 1234);
      expect(await File(item.filePath).exists(), isTrue);
      expect(await File(item.subtitlePath!).exists(), isTrue);
      expect(await File(item.coverPath!).exists(), isTrue);
      expect(await File(item.scriptPath!).exists(), isTrue);
      expect(
        outcome.coverMatchImagePaths.map((path) => p.basename(path)),
        contains('chosen.jpg'),
      );
      expect(
        Directory(outcome.zipExtractedDir!).path.split('/').last,
        startsWith(ImportTempArtifacts.zipExtractPrefix),
      );
      expect(
        await File('${directory.path}/imports/skipped.mp3').exists(),
        isFalse,
      );
      expect(
        await File('${outcome.zipExtractedDir}/skipped.mp3').exists(),
        isFalse,
      );
      expect(
        await File('${outcome.zipExtractedDir}/skipped.srt').exists(),
        isFalse,
      );

      await service.cleanupImportArtifacts(
        extractedDir: outcome.zipExtractedDir,
      );
      expect(await Directory(outcome.zipExtractedDir!).exists(), isFalse);
      expect(await File(item.filePath).exists(), isTrue);
    },
  );

  test('resonance.import.zip.cleans-temporary-extraction', () async {
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('zip_cleanup_');
    final service = ImportService(
      importDirectory: '${directory.path}/imports',
      mediaDurationResolver: (_) async => 1,
    );

    // 成功：清理解压目录，但保留已转存到 imports 的媒体文件。
    final successZip = await _zip(
      directory,
      'success.zip',
      Archive()..addFile(ArchiveFile('success.mp3', 3, [1, 2, 3])),
    );
    final success = await service.importPreview(
      await service.prepareZipPreview(successZip.path),
    );
    final successTemp = success.zipExtractedDir!;
    final persistedMedia = success.result.succeeded.single.filePath;
    await service.cleanupImportArtifacts(extractedDir: successTemp);
    expect(await Directory(successTemp).exists(), isFalse);
    expect(await File(persistedMedia).exists(), isTrue);

    // 失败：解压密码错误后，_extractZip 自行删除刚创建的 omao_zip_ 目录。
    final encryptedZip = await _zip(
      directory,
      'encrypted.zip',
      Archive()..addFile(ArchiveFile('encrypted.mp3', 3, [1, 2, 3])),
      password: 'correct',
    );
    final encryptedPreview = await service.prepareZipPreview(encryptedZip.path);
    final beforeFailure = await _zipTempDirectories();
    await expectLater(
      service.importPreview(encryptedPreview, password: 'wrong'),
      throwsA(isA<Exception>()),
    );
    expect(await _zipTempDirectories(), beforeFailure);

    // 取消：流程放弃已解压结果时，调用同一 cleanup 合同清理临时目录。
    final cancelledZip = await _zip(
      directory,
      'cancelled.zip',
      Archive()..addFile(ArchiveFile('cancelled.mp3', 3, [1, 2, 3])),
    );
    final cancelled = await service.importPreview(
      await service.prepareZipPreview(cancelledZip.path),
    );
    final cancelledTemp = cancelled.zipExtractedDir!;
    await service.cleanupImportArtifacts(extractedDir: cancelledTemp);
    expect(await Directory(cancelledTemp).exists(), isFalse);
  });

  test('resonance.import.cancellation.stops-before-zip-extraction', () async {
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('zip_cancel_');
    final zip = await _zip(
      directory,
      'cancel.zip',
      Archive()..addFile(ArchiveFile('cancel.mp3', 3, [1, 2, 3])),
    );
    final service = ImportService(
      importDirectory: '${directory.path}/imports',
      mediaDurationResolver: (_) async => 1,
    );
    final cancellation = ImportCancellationToken()..cancel();
    final beforeCancellation = await _zipTempDirectories();

    await expectLater(
      service.importPreview(
        await service.prepareZipPreview(zip.path),
        cancellationToken: cancellation,
      ),
      throwsA(isA<ImportCancelledException>()),
    );
    expect(await _zipTempDirectories(), beforeCancellation);
    expect(await Directory('${directory.path}/imports').exists(), isFalse);
  });

  test(
    'resonance.import.cancellation.stops-active-zip-worker-and-cleans-artifacts',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory(
        'zip_cancel_worker_',
      );
      final archive =
          Archive()..addFile(
            ArchiveFile(
              'cancel.mp3',
              4 * 1024 * 1024,
              List.filled(4 * 1024 * 1024, 7),
            ),
          );
      final zip = await _zip(directory, 'cancel-worker.zip', archive);
      final cancellation = ImportCancellationToken();
      late ImportService service;
      var workerStarted = false;
      String? extractedDirectory;
      service = ImportService(
        importDirectory: '${directory.path}/imports',
        mediaDurationResolver: (_) async => 1,
        onZipExtractionDirectoryCreated: (path) {
          extractedDirectory = path;
        },
        onZipWorkerStarted: () {
          workerStarted = true;
          cancellation.cancel();
          service.cancelActiveZipExtraction();
        },
      );

      await expectLater(
        service.importPreview(
          await service.prepareZipPreview(zip.path),
          cancellationToken: cancellation,
        ),
        throwsA(isA<ImportCancelledException>()),
      );

      expect(workerStarted, isTrue);
      expect(extractedDirectory, isNotNull);
      expect(await Directory(extractedDirectory!).exists(), isFalse);
      expect(await Directory('${directory.path}/imports').exists(), isFalse);
    },
  );

  test(
    'resonance.import.cancellation.cleans-media-created-before-duration-resolves',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory(
        'file_cancel_media_',
      );
      final source = File('${directory.path}/cancel.mp3');
      await source.writeAsBytes([1, 2, 3]);
      final cancellation = ImportCancellationToken();
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
        mediaDurationResolver: (_) async {
          cancellation.cancel();
          return 1;
        },
      );

      await expectLater(
        service.importPreview(
          await service.prepareFilesPreview([source.path]),
          cancellationToken: cancellation,
        ),
        throwsA(isA<ImportCancelledException>()),
      );

      expect(
        await File('${directory.path}/imports/cancel.mp3').exists(),
        isFalse,
      );
    },
  );

  test(
    'resonance.import.cancellation.zipcrypto-cleans-compressed-artifacts',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zipcrypto_cancel_');
      final source = File('${directory.path}/slow.mp3');
      await source.writeAsBytes(List.filled(4 * 1024 * 1024, 3));
      final created = await Process.run('zip', [
        '-j',
        '-P',
        'secret',
        'zipcrypto.zip',
        source.path,
      ], workingDirectory: directory.path);
      expect(created.exitCode, 0, reason: created.stderr.toString());
      final cancellation = ImportCancellationToken();
      late ImportService service;
      service = ImportService(
        importDirectory: '${directory.path}/imports',
        mediaDurationResolver: (_) async => 1,
        onZipWorkerStarted: () {
          cancellation.cancel();
          service.cancelActiveZipExtraction();
        },
      );
      final before = await _zipTempDirectories();

      await expectLater(
        service.importPreview(
          await service.prepareZipPreview('${directory.path}/zipcrypto.zip'),
          password: 'secret',
          cancellationToken: cancellation,
        ),
        throwsA(isA<ImportCancelledException>()),
      );

      expect(await _zipTempDirectories(), before);
      expect(await Directory('${directory.path}/imports').exists(), isFalse);
    },
  );

  test(
    'resonance.import.cancellation.worker-completion-race-is-terminal',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_worker_race_');
      final zip = await _zip(
        directory,
        'race.zip',
        Archive()..addFile(ArchiveFile('race.mp3', 3, [1, 2, 3])),
      );
      final cancellation = ImportCancellationToken();
      late ImportService service;
      service = ImportService(
        importDirectory: '${directory.path}/imports',
        mediaDurationResolver: (_) async => 1,
        onZipWorkerStarted: () {
          Future<void>(() {
            cancellation.cancel();
            service.cancelActiveZipExtraction();
          });
        },
      );
      final before = await _zipTempDirectories();

      try {
        final outcome = await service.importPreview(
          await service.prepareZipPreview(zip.path),
          cancellationToken: cancellation,
        );
        await service.cleanupImportArtifacts(
          extractedDir: outcome.zipExtractedDir,
        );
        expect(outcome.result.succeeded, hasLength(1));
      } on ImportCancelledException {
        expect(await Directory('${directory.path}/imports').exists(), isFalse);
      }

      expect(await _zipTempDirectories(), before);
    },
  );
}

Future<File> _zip(
  Directory directory,
  String name,
  Archive archive, {
  String? password,
}) async {
  final zip = File('${directory.path}/$name');
  await zip.writeAsBytes(ZipEncoder(password: password).encode(archive));
  return zip;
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
