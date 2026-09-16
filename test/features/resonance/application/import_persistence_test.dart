import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/file_manager.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/providers/audio_analysis_providers.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_analysis_service.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:riverpod/riverpod.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  test('resonance.import.confirm-persists-entry', () async {
    final harness = await _ImportHarness.create();
    addTearDown(harness.dispose);
    final media = await harness.file('night.mp3');

    await harness.importPaths([media]);

    final entry = (await harness.repository.getAllEntries()).single;
    expect(entry.title, 'night');
    expect(entry.durationMs, 4567);
    expect(await File(entry.filePath).exists(), isTrue);
  });

  test('resonance.import.title.deduplicates-sequentially', () async {
    final harness = await _ImportHarness.create();
    addTearDown(harness.dispose);
    final paths = await Future.wait([
      harness.file('同名.mp3'),
      harness.file('同名.wav'),
      harness.file('同名.m4a'),
      harness.file('同名.aac'),
    ]);

    await harness.importPaths(paths.take(3).toList());
    await harness.importPaths([paths.last]);

    expect(
      (await harness.repository.getAllEntries()).map((entry) => entry.title),
      containsAllInOrder(['同名', '同名1', '同名2', '同名3']),
    );
  });

  test('resonance.import.confirm-persists-resources', () async {
    final harness = await _ImportHarness.create();
    addTearDown(harness.dispose);
    final paths = await Future.wait([
      harness.file('night.mp3'),
      harness.file('night.srt'),
      harness.file('night.jpg'),
      harness.file('night.txt'),
    ]);

    await harness.importPaths(paths);

    final entry = (await harness.repository.getAllEntries()).single;
    expect(await File(entry.coverPath!).exists(), isTrue);
    expect(
      await File(
        (await harness.repository.getSubtitlesForEntry(
          entry.id,
        )).single.filePath,
      ).exists(),
      isTrue,
    );
    expect(
      await File(
        (await harness.repository.getScriptFilePathForEntry(entry.id))!,
      ).exists(),
      isTrue,
    );
  });

  test('resonance.import.confirm-skips-unselected-resources', () async {
    final harness = await _ImportHarness.create();
    addTearDown(harness.dispose);
    final paths = await Future.wait([
      harness.file('night.mp3'),
      harness.file('night.srt'),
      harness.file('night.jpg'),
      harness.file('night.txt'),
    ]);
    final preview = await harness.service.prepareFilesPreview(paths);
    harness.notifier.state = ImportState(
      status: ImportStatus.preview,
      preview: preview.copyWith(
        items:
            preview.items
                .map((item) => item.copyWith(selected: item.isMedia))
                .toList(),
      ),
    );

    await harness.notifier.importSelected();

    final entry = (await harness.repository.getAllEntries()).single;
    expect(entry.coverPath, isNull);
    expect(await harness.repository.getSubtitlesForEntry(entry.id), isEmpty);
    expect(
      await harness.repository.getScriptFilePathForEntry(entry.id),
      isNull,
    );
  });

  test('resonance.import.confirm-persists-failures', () async {
    final harness = await _ImportHarness.create(
      duration: (path) async {
        if (path.endsWith('broken.mp3')) throw Exception('unreadable');
        return 4567;
      },
    );
    addTearDown(harness.dispose);
    final paths = await Future.wait([
      harness.file('good.mp3'),
      harness.file('broken.mp3'),
    ]);

    await harness.importPaths(paths);

    expect(
      (await harness.repository.getAllEntries()).map((entry) => entry.title),
      ['good'],
    );
    expect(
      (await harness.repository.getAllEntries()).map((entry) => entry.title),
      isNot(contains('broken')),
    );
  });

  test('resonance.import.confirm.files-persists-resources', () async {
    final harness = await _ImportHarness.create();
    addTearDown(harness.dispose);
    final paths = await Future.wait([
      harness.file('files.mp3'),
      harness.file('files.srt'),
      harness.file('files.jpg'),
      harness.file('files.txt'),
    ]);

    await harness.importPaths(paths);

    final entry = (await harness.repository.getAllEntries()).single;
    expect(await File(entry.filePath).exists(), isTrue);
    expect(await File(entry.coverPath!).exists(), isTrue);
    expect(await harness.repository.getSubtitlesForEntry(entry.id), isNotEmpty);
    expect(
      await harness.repository.getScriptFilePathForEntry(entry.id),
      isNotNull,
    );
  });

  test('resonance.import.confirm.zip-persists-resources', () async {
    final harness = await _ImportHarness.create();
    addTearDown(harness.dispose);
    final archive =
        Archive()
          ..addFile(ArchiveFile('zip.mp3', 3, [1, 2, 3]))
          ..addFile(ArchiveFile('zip.srt', 3, [1, 2, 3]))
          ..addFile(ArchiveFile('zip.jpg', 3, [1, 2, 3]))
          ..addFile(ArchiveFile('zip.txt', 3, [1, 2, 3]));
    final zip = File('${harness.directory.path}/resources.zip');
    await zip.writeAsBytes(ZipEncoder().encode(archive)!);
    harness.notifier.state = ImportState(
      status: ImportStatus.preview,
      preview: await harness.service.prepareZipPreview(zip.path),
    );

    await harness.notifier.importSelected();

    final entry = (await harness.repository.getAllEntries()).single;
    expect(await File(entry.filePath).exists(), isTrue);
    expect(await File(entry.coverPath!).exists(), isTrue);
    expect(await harness.repository.getSubtitlesForEntry(entry.id), isNotEmpty);
    expect(
      await harness.repository.getScriptFilePathForEntry(entry.id),
      isNotNull,
    );
  });
}

class _ImportHarness {
  _ImportHarness._(
    this.resources,
    this.directory,
    this.repository,
    this.service,
    this.container,
  );

  final TestResources resources;
  final Directory directory;
  final ResonanceRepositoryImpl repository;
  final ImportService service;
  final ProviderContainer container;

  ImportProgressNotifier get notifier =>
      container.read(importProgressNotifierProvider.notifier);

  static Future<_ImportHarness> create({
    MediaDurationResolver? duration,
  }) async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final directory = await resources.temporaryDirectory(
      'import_persistence_',
      parent: Directory.current,
    );
    final imports = Directory('${directory.path}/imports');
    final repository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(
        importDirectory: imports.path,
        userRoot: directory.path,
      ),
    );
    final service = ImportService(
      importDirectory: imports.path,
      mediaDurationResolver: duration ?? (_) async => 4567,
    );
    final container = resources.providerContainer(
      overrides: [
        importServiceProvider.overrideWith((ref) async => service),
        resonanceRepositoryProvider.overrideWithValue(repository),
        fileManagerProvider.overrideWithValue(FileManager(imports.path)),
        audioAnalysisServiceProvider.overrideWithValue(_NoopAnalysisService()),
      ],
    );
    return _ImportHarness._(
      resources,
      directory,
      repository,
      service,
      container,
    );
  }

  Future<String> file(String name) async {
    final file = File('${directory.path}/$name');
    await file.writeAsBytes([1, 2, 3]);
    return file.path;
  }

  Future<void> importPaths(List<String> paths) async {
    notifier.state = ImportState(
      status: ImportStatus.preview,
      preview: await service.prepareFilesPreview(paths),
    );
    await notifier.importSelected();
  }

  Future<void> dispose() => resources.dispose();
}

class _NoopAnalysisService extends AudioAnalysisService {
  @override
  Future<String> analyzeAndSave({
    required String audioFilePath,
    required int entryId,
    required String importDir,
  }) async => '$importDir/signal_$entryId.json';
}
