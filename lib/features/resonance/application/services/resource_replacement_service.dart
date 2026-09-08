import 'dart:io';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

import '../../domain/models/subtitle.dart';
import '../../domain/repositories/resonance_repository.dart';
import 'subtitle_service.dart';

/// Replaces resources attached to an entry while keeping the old resource
/// intact until the new database record has been committed.
class ResourceReplacementService {
  ResourceReplacementService({
    required ResonanceRepository repository,
    required SubtitleService subtitleService,
  }) : _repository = repository,
       _subtitleService = subtitleService;

  final ResonanceRepository _repository;
  final SubtitleService _subtitleService;

  Future<void> replaceSubtitle({
    required int entryId,
    required String newPath,
  }) async {
    late final SubtitleRef newSubtitle;
    try {
      newSubtitle = await _validatedSubtitle(entryId, newPath);
    } catch (_) {
      await _deleteIfExists(newPath);
      rethrow;
    }
    final oldSubtitles = await _repository.getSubtitlesForEntry(entryId);

    try {
      await _repository.deleteSubtitlesForEntry(entryId);
      await _repository.insertSubtitle(newSubtitle);
    } catch (error) {
      await _restoreSubtitles(entryId, oldSubtitles);
      await _deleteIfUnreferenced(newPath, oldSubtitles.map((s) => s.filePath));
      rethrow;
    }

    for (final subtitle in oldSubtitles) {
      await _deleteIfExistsUnlessSame(subtitle.filePath, newPath);
    }
  }

  Future<void> replaceScript({
    required int entryId,
    required String newPath,
  }) async {
    final oldPath = await _repository.getScriptFilePathForEntry(entryId);

    try {
      await _repository.deleteScriptFilesForEntry(entryId);
      await _repository.insertScriptFile(entryId, newPath);
    } catch (error) {
      await _repository.deleteScriptFilesForEntry(entryId);
      if (oldPath != null) {
        await _repository.insertScriptFile(entryId, oldPath);
      }
      if (oldPath == null || !_samePath(oldPath, newPath)) {
        await _deleteIfExists(newPath);
      }
      rethrow;
    }

    if (oldPath != null) {
      await _deleteIfExistsUnlessSame(oldPath, newPath);
    }
  }

  Future<SubtitleRef> _validatedSubtitle(int entryId, String path) async {
    final ext = p.extension(path).toLowerCase().replaceFirst('.', '');
    final format =
        SubtitleFormat.values
            .where((candidate) => candidate.name == ext)
            .firstOrNull;
    if (format == null) {
      throw Exception('不支持的字幕格式: .$ext');
    }

    final content = await _subtitleService.readTextFile(path);
    if (content.trim().isEmpty) {
      throw Exception('字幕文件为空');
    }

    final subtitle = SubtitleRef(
      id: 0,
      entryId: entryId,
      language: 'default',
      filePath: path,
      format: format,
    );
    try {
      if (_subtitleService.parse(subtitle, content).cues.isEmpty) {
        throw Exception('字幕内容为空或格式不受支持');
      }
    } on Exception {
      rethrow;
    } catch (_) {
      throw Exception('字幕解析失败，请检查字幕格式或编码');
    }
    return subtitle;
  }

  Future<void> _restoreSubtitles(
    int entryId,
    List<SubtitleRef> subtitles,
  ) async {
    await _repository.deleteSubtitlesForEntry(entryId);
    for (final subtitle in subtitles) {
      await _repository.insertSubtitle(subtitle.copyWith(id: 0));
    }
  }

  Future<void> _deleteIfUnreferenced(
    String path,
    Iterable<String> oldPaths,
  ) async {
    if (!oldPaths.any((oldPath) => _samePath(oldPath, path))) {
      await _deleteIfExists(path);
    }
  }

  Future<void> _deleteIfExistsUnlessSame(String oldPath, String newPath) async {
    if (!_samePath(oldPath, newPath)) {
      await _deleteIfExists(oldPath);
    }
  }

  Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  bool _samePath(String left, String right) =>
      p.normalize(p.absolute(left)) == p.normalize(p.absolute(right));
}
