import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'media_support.dart';

/// Stores manually imported resources in an entry-scoped directory.
///
/// Resource names are intentionally opaque: the database associates a resource
/// with an audio entry, so source file names must not be used as identifiers.
class ResourceImportFileStorage {
  ResourceImportFileStorage({Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Uuid _uuid;

  Future<String> copyToEntryDirectory({
    required String importDirectory,
    required int entryId,
    required String resourceType,
    required PlatformFile file,
  }) async {
    final destination = _destinationFile(
      importDirectory: importDirectory,
      entryId: entryId,
      resourceType: resourceType,
      extension: p.extension(file.name).toLowerCase(),
    );
    await destination.parent.create(recursive: true);

    await ResonanceMediaSupport.runWithPendingFsRetry(() async {
      final stream = file.readStream;
      if (stream != null) {
        final sink = destination.openWrite();
        try {
          await sink.addStream(stream);
        } finally {
          await sink.close();
        }
        return;
      }

      final bytes = file.bytes;
      if (bytes != null) {
        await destination.writeAsBytes(bytes, flush: true);
        return;
      }

      final sourcePath = file.path?.trim();
      if (sourcePath == null || sourcePath.isEmpty) {
        throw Exception('系统未返回可读取的文件内容，请换用“文件”来源后重试');
      }

      final source = File(sourcePath);
      if (!await source.exists()) {
        throw Exception('所选文件无法读取: ${file.name}');
      }

      final sink = destination.openWrite();
      try {
        await sink.addStream(source.openRead());
      } finally {
        await sink.close();
      }
    });

    return destination.path;
  }

  /// Moves a resource already staged by the initial import into the same
  /// entry-scoped layout used by manual resource replacement.
  Future<String> moveFileToEntryDirectory({
    required String importDirectory,
    required int entryId,
    required String resourceType,
    required String sourcePath,
  }) async {
    final source = File(sourcePath);
    final destination = _destinationFile(
      importDirectory: importDirectory,
      entryId: entryId,
      resourceType: resourceType,
      extension: p.extension(sourcePath).toLowerCase(),
    );
    await destination.parent.create(recursive: true);

    try {
      await ResonanceMediaSupport.runWithPendingFsRetry(
        () => source.rename(destination.path),
      );
    } on FileSystemException {
      try {
        await ResonanceMediaSupport.runWithPendingFsRetry(() async {
          final sink = destination.openWrite();
          try {
            await sink.addStream(source.openRead());
          } finally {
            await sink.close();
          }
        });
        await ResonanceMediaSupport.runWithPendingFsRetry(source.delete);
      } catch (_) {
        if (await destination.exists()) {
          await destination.delete();
        }
        rethrow;
      }
    }

    return destination.path;
  }

  File _destinationFile({
    required String importDirectory,
    required int entryId,
    required String resourceType,
    required String extension,
  }) {
    return File(
      p.join(
        importDirectory,
        'entries',
        entryId.toString(),
        resourceType,
        '${_uuid.v4()}$extension',
      ),
    );
  }
}
