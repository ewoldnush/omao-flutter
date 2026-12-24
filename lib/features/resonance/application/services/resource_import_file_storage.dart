import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'media_support.dart';
import 'import_artifact_inventory.dart';
import 'import_preparation_artifacts.dart';

/// Stores manually imported resources in an entry-scoped directory.
///
/// Resource names are intentionally opaque: the database associates a resource
/// with an audio entry, so source file names must not be used as identifiers.
class ResourceImportFileStorage {
  ResourceImportFileStorage({Uuid? uuid, this.nativeImportLibraryPath})
    : _uuid = uuid ?? const Uuid();

  final Uuid _uuid;
  final String? nativeImportLibraryPath;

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

    final artifacts = ImportPreparationArtifacts(
      importDirectory: importDirectory,
      nativeLibraryPathForTesting: nativeImportLibraryPath,
    );
    final itemId = 'manual-$entryId-$resourceType';
    String nextName(int _) =>
        '${_uuid.v4()}${p.extension(file.name).toLowerCase()}';
    try {
      final stream = file.readStream;
      if (stream != null) {
        return await artifacts.writeStream(
          itemId: itemId,
          parent: destination.parent.path,
          nameForAttempt: nextName,
          openStream: () => stream,
          replayable: false,
        );
      }

      final bytes = file.bytes;
      if (bytes != null) {
        return await artifacts.writeBytes(
          itemId: itemId,
          parent: destination.parent.path,
          nameForAttempt: nextName,
          bytes: bytes,
          flush: true,
        );
      }

      final sourcePath = file.path?.trim();
      if (sourcePath == null || sourcePath.isEmpty) {
        throw Exception('系统未返回可读取的文件内容，请换用“文件”来源后重试');
      }

      final source = File(sourcePath);
      if (!await source.exists()) {
        throw Exception('所选文件无法读取: ${file.name}');
      }

      return await artifacts.writeStream(
        itemId: itemId,
        parent: destination.parent.path,
        nameForAttempt: nextName,
        openStream: source.openRead,
      );
    } finally {
      unawaited(artifacts.retainAll());
    }
  }

  /// Moves a resource already staged by the initial import into the same
  /// entry-scoped layout used by manual resource replacement.
  Future<String> moveFileToEntryDirectory({
    required String importDirectory,
    required int entryId,
    required String resourceType,
    required String sourcePath,
    ImportPreparationArtifacts? preparationArtifacts,
    String? preparationItemId,
  }) async {
    final source = File(sourcePath);
    final initial = _destinationFile(
      importDirectory: importDirectory,
      entryId: entryId,
      resourceType: resourceType,
      extension: p.extension(sourcePath).toLowerCase(),
    );
    await initial.parent.create(recursive: true);
    final artifacts =
        preparationArtifacts ??
        ImportPreparationArtifacts(
          importDirectory: importDirectory,
          nativeLibraryPathForTesting: nativeImportLibraryPath,
        );
    final itemId = preparationItemId ?? 'entry-$entryId-$resourceType';
    artifacts.ensureItem(itemId);
    try {
      var renameFailed = false;
      for (var attempt = 0; attempt <= 100; attempt++) {
        final destination =
            attempt == 0
                ? initial
                : _destinationFile(
                  importDirectory: importDirectory,
                  entryId: entryId,
                  resourceType: resourceType,
                  extension: p.extension(sourcePath).toLowerCase(),
                );
        final reservation = ImportTargetOccupancy.instance.tryReserve(
          importsRoot: artifacts.importsRoot,
          targetPath: p.absolute(destination.path),
        );
        if (reservation == null) continue;
        try {
          if (await destination.exists()) continue;
          try {
            await ResonanceMediaSupport.runWithPendingFsRetry(
              () => source.rename(destination.path),
            );
            artifacts.candidate(
              itemId,
              destination.path,
              'Resource rename ownership is unconfirmed',
            );
            return destination.path;
          } on FileSystemException {
            artifacts.candidate(
              itemId,
              destination.path,
              'Resource rename outcome is unconfirmed',
            );
            if (!await source.exists()) rethrow;
            renameFailed = true;
            break;
          }
        } finally {
          reservation.release();
        }
      }
      if (!renameFailed) throw StateError('File name conflict limit exceeded');
      final path = await artifacts.writeStream(
        itemId: itemId,
        parent: initial.parent.path,
        nameForAttempt:
            (_) => '${_uuid.v4()}${p.extension(sourcePath).toLowerCase()}',
        openStream: source.openRead,
        allowFailureCleanup: false,
      );
      await ResonanceMediaSupport.runWithPendingFsRetry(source.delete);
      return path;
    } finally {
      if (preparationArtifacts == null) unawaited(artifacts.retainAll());
    }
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
