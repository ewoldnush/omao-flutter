import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/services/collection_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_collection.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late Directory files;
  late CollectionService service;
  late TestResources resources;

  setUp(() async {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    files = await resources.temporaryDirectory(
      '.collection_service_test_',
      parent: Directory.current,
    );
    final importDirectory = Directory('${files.path}/imports');
    final repository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(
        importDirectory: importDirectory.path,
        userRoot: files.path,
      ),
    );
    service = CollectionService(repository);
  });

  tearDown(() => resources.dispose());

  test('resonance.collection.rename-from-list', () async {
    final collection = await _create(service, '列表中的合集');

    await service.renameCollection(collection, '列表的新名称');

    expect((await service.getCollection(collection.id))!.title, '列表的新名称');
  });

  test('resonance.collection.rename-from-detail', () async {
    final collection = await _create(service, '合集内的合集');

    await service.renameCollection(collection, '合集内的新名称');

    expect((await service.getCollection(collection.id))!.title, '合集内的新名称');
  });

  test('resonance.collection.delete-from-list', () async {
    final collection = await _create(service, '列表中待删除');

    await service.deleteCollection(collection.id);

    expect(await service.getCollection(collection.id), isNull);
  });

  test('resonance.collection.delete-from-detail', () async {
    final collection = await _create(service, '合集内待删除');

    await service.deleteCollection(collection.id);

    expect(await service.getCollection(collection.id), isNull);
  });

  test('resonance.collection.replace-cover', () async {
    final oldCover = await _writeFile(
      files,
      'imports/old-cover.jpg',
      'old cover',
    );
    final sourceCover = await _writeFile(
      files,
      'picked/new-cover.jpg',
      'new cover',
    );
    final collection = await _create(service, '封面合集', coverPath: oldCover.path);

    await service.replaceCollectionCover(
      collection,
      sourcePath: sourceCover.path,
      importDirectory: '${files.path}/imports',
    );

    final updated = (await service.getCollection(collection.id))!;
    expect(updated.coverPath, isNot(oldCover.path));
    expect(await File(updated.coverPath!).readAsString(), 'new cover');
    expect(await oldCover.exists(), isFalse);
    expect(await sourceCover.exists(), isTrue);
  });
}

Future<AudioCollection> _create(
  CollectionService service,
  String title, {
  String? coverPath,
}) async {
  final id = await service.createCollection(
    AudioCollection(id: 0, title: title, coverPath: coverPath),
  );
  return (await service.getCollection(id))!;
}

Future<File> _writeFile(
  Directory root,
  String relativePath,
  String contents,
) async {
  final file = File('${root.path}/$relativePath');
  await file.parent.create(recursive: true);
  await file.writeAsString(contents);
  return file;
}
