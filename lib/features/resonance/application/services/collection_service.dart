import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../domain/models/audio_collection.dart';
import '../../domain/models/audio_entry.dart';
import '../../domain/repositories/resonance_repository.dart';

/// Manages audio collection CRUD and entry membership.
class CollectionService {
  final ResonanceRepository _repository;

  CollectionService(this._repository);

  Future<List<AudioCollection>> getAllCollections() =>
      _repository.getAllCollections();

  Future<AudioCollection?> getCollection(int id) =>
      _repository.getCollection(id);

  Future<int> createCollection(AudioCollection collection) =>
      _repository.createCollection(collection);

  /// Generate a unique collection title, appending 1, 2, 3... if duplicated.
  Future<String> uniqueCollectionTitle(
    String desired, {
    String? excludeTitle,
  }) async {
    final allTitles = await _repository.getAllCollectionTitles();
    final others =
        excludeTitle != null
            ? allTitles.where((t) => t != excludeTitle).toSet()
            : allTitles.toSet();
    if (!others.contains(desired)) return desired;
    var suffix = 1;
    while (others.contains('$desired$suffix')) {
      suffix++;
    }
    return '$desired$suffix';
  }

  Future<void> updateCollection(AudioCollection collection) =>
      _repository.updateCollection(collection);

  /// Renames a collection, resolving title conflicts consistently for every UI
  /// entry point.
  Future<void> renameCollection(
    AudioCollection collection,
    String desiredTitle,
  ) async {
    final uniqueTitle = await uniqueCollectionTitle(
      desiredTitle,
      excludeTitle: collection.title,
    );
    await updateCollection(collection.copyWith(title: uniqueTitle));
  }

  /// Copies a selected cover into user storage and updates the collection only
  /// after the copy succeeds. The prior cover is removed after the database
  /// update, so a failed update never loses the active cover.
  Future<void> replaceCollectionCover(
    AudioCollection collection, {
    required String sourcePath,
    required String importDirectory,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('封面文件不存在', sourcePath);
    }

    final importDir = Directory(importDirectory);
    await importDir.create(recursive: true);
    final fileName = p.basename(source.path);
    var destinationPath = p.join(importDir.path, fileName);
    var counter = 1;
    while (await File(destinationPath).exists()) {
      final baseName = p.basenameWithoutExtension(fileName);
      final extension = p.extension(fileName);
      destinationPath = p.join(importDir.path, '$baseName($counter)$extension');
      counter++;
    }

    final destination = await source.copy(destinationPath);
    try {
      await updateCollection(collection.copyWith(coverPath: destination.path));
    } catch (_) {
      if (await destination.exists()) await destination.delete();
      rethrow;
    }

    final oldCoverPath = collection.coverPath;
    if (oldCoverPath == null || p.equals(oldCoverPath, destination.path)) {
      return;
    }
    final oldCover = File(oldCoverPath);
    if (await oldCover.exists()) await oldCover.delete();
  }

  Future<void> deleteCollection(int id) => _repository.deleteCollection(id);

  Stream<List<AudioCollection>> watchCollections() =>
      _repository.watchCollections();

  Future<void> addEntryToCollection(int entryId, int collectionId) =>
      _repository.addEntryToCollection(entryId, collectionId);

  Future<void> addEntriesToCollection(List<int> entryIds, int collectionId) =>
      _repository.addEntriesToCollection(entryIds, collectionId);

  Future<void> removeEntryFromCollection(int entryId, int collectionId) =>
      _repository.removeEntryFromCollection(entryId, collectionId);

  Future<List<AudioEntry>> getEntriesForCollection(int collectionId) =>
      _repository.getEntriesForCollection(collectionId);

  Stream<List<AudioEntry>> watchEntriesForCollection(int collectionId) =>
      _repository.watchEntriesForCollection(collectionId);

  Future<void> reorderEntriesInCollection(
    int collectionId,
    List<int> entryIds,
  ) => _repository.reorderEntriesInCollection(collectionId, entryIds);
}
