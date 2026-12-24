import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/logging/app_logger.dart';
import '../../../../core/storage/anchored_basename_matcher.dart';
import '../../../../core/storage/anchored_file_system.dart';
import '../../../../core/storage/conservative_media_path_resolver.dart';
import '../../domain/models/import_cleanup_contract.dart';

/// The caller must guarantee that this root has not been published and that
/// no process can write it until [ImportOrphanCleanup.run] has returned.
class ImportOrphanScanContext {
  const ImportOrphanScanContext({
    required this.userRoot,
    required this.beforeMigration,
    required this.afterMigration,
    required this.initializationWindowConfirmed,
    this.otherDatabaseKnown = false,
  });

  final String userRoot;
  final ImportReferenceSnapshot beforeMigration;
  final ImportReferenceSnapshot afterMigration;
  final bool initializationWindowConfirmed;
  final bool otherDatabaseKnown;
}

class ImportOrphanScanResult {
  const ImportOrphanScanResult({required this.skipped, this.deleted = 0});
  final bool skipped;
  final int deleted;
}

/// Independent of storage initialization; a complete, exclusive initialization
/// window and both raw database snapshots are supplied by its caller.
class ImportOrphanCleanup {
  ImportOrphanCleanup({AnchoredFileSystem? fileSystem}) : _fileSystem = fileSystem;
  final AnchoredFileSystem? _fileSystem;

  Future<ImportOrphanScanResult> run(ImportOrphanScanContext context) async {
    final anchors = <AnchoredPath>[];
    try {
      final root = context.userRoot;
      if (!context.initializationWindowConfirmed ||
          context.otherDatabaseKnown ||
          context.beforeMigration.status != ImportReferenceSnapshotStatus.complete ||
          context.afterMigration.status != ImportReferenceSnapshotStatus.complete ||
          !p.isAbsolute(root) || p.normalize(root) != root ||
          p.basename(p.dirname(root)) != 'users') {
        return _skip('initialization window or reference context unavailable');
      }
      final fs = _fileSystem ?? AnchoredFileSystem();
      final rootAnchor = fs.openRoot(root);
      anchors.add(rootAnchor);
      final imports = p.join(root, 'imports');
      final db = p.join(root, 'omao.db');
      final files = <String, AnchoredPath>{};
      final allFiles = <String, AnchoredPath>{};
      final directories = <AnchoredPath>[];
      var hasImports = false;

      // Enumerate the complete user root first, including locations where a
      // database backup could live. Never follow links or cross the root.
      Future<void> visit(AnchoredPath directory) async {
        final cursor = directory.readDirectory();
        try {
          while (true) {
            final entry = cursor.next();
            if (entry == null) break;
            if (entry.type == AnchoredEntryType.unsupported) {
              throw StateError('Unsupported entry in user root');
            }
            final child = directory.openChild(
              entry.name,
              directory: entry.type == AnchoredEntryType.directory,
            );
            anchors.add(child);
            if (entry.type == AnchoredEntryType.directory) {
              if (child.path == imports) hasImports = true;
              if (p.isWithin(imports, child.path)) directories.add(child);
              await visit(child);
            } else {
              if (_databaseName(child.path, db)) {
                throw StateError('Another database candidate exists');
              }
              if (!_currentDatabaseFile(child.path, db)) {
                final file = await File(child.path).open();
                try {
                  final bytes = await file.read(16);
                  if (!child.revalidate()) throw StateError('File changed');
                  if (bytes.length == 16 &&
                      ascii.decode(bytes, allowInvalid: true) == 'SQLite format 3\u0000') {
                    throw StateError('Another SQLite database exists');
                  }
                } finally {
                  await file.close();
                }
              }
              allFiles[child.path] = child;
              if (p.isWithin(imports, child.path)) files[child.path] = child;
            }
          }
          if (!directory.revalidate()) throw StateError('Directory changed');
        } finally {
          cursor.close();
        }
      }

      await visit(rootAnchor);
      if (!hasImports) return const ImportOrphanScanResult(skipped: false);
      final index = await MediaBasenameIndex.build(
        imports,
        reader: _SnapshotReader(files.keys.toList()),
      );
      if (!index.complete) return _skip('incomplete imports listing');
      final resolver = ConservativeMediaPathResolver(
        userRoot: root,
        imports: imports,
        index: index,
        matcher: AnchoredBasenameMatcher(userRoot: root, fileSystem: fs),
        compareNames: (_, _) => FilenameComparison.uncertain,
      );
      final protected = <String>{};
      final protectedObjects = <(int, int)>{};
      final references = [
        ...context.beforeMigration.references,
        ...context.afterMigration.references,
      ];
      for (final reference in references) {
        final resolution = await resolver.resolve(reference.storedPath);
        if (resolution.status == MediaReferenceStatus.missing) continue;
        if (resolution.status != MediaReferenceStatus.mapped ||
            resolution.mappedPath == null) {
          return _skip('reference cannot be resolved safely');
        }
        final path = resolution.mappedPath!;
        final anchor = allFiles[path];
        if (anchor == null || !anchor.revalidate()) {
          return _skip('reference identity cannot be confirmed');
        }
        if (p.isWithin(imports, path)) protected.add(path);
        protectedObjects.add((anchor.device, anchor.inode));
      }
      // No deletion begins until all entries and reference identities have
      // been checked. The caller holds the exclusive window throughout.
      for (final anchor in anchors) {
        if (!anchor.revalidate()) return _skip('entry identity changed');
      }
      var deleted = 0;
      for (final entry in files.entries) {
        final anchor = entry.value;
        if (protected.contains(entry.key) ||
            protectedObjects.contains((anchor.device, anchor.inode))) continue;
        try {
          if (!anchor.revalidate()) continue;
          await File(entry.key).delete();
          deleted++;
        } catch (error) {
          AppLogger().warning('[Import] orphan deletion failed: $error');
        }
      }
      directories.sort((a, b) => b.path.length.compareTo(a.path.length));
      for (final directory in directories) {
        try {
          if (directory.revalidate()) await Directory(directory.path).delete();
        } on FileSystemException {
          // Nonempty or unavailable directories are retained.
        }
      }
      return ImportOrphanScanResult(skipped: false, deleted: deleted);
    } catch (error, stackTrace) {
      AppLogger().error('[Import] orphan scan skipped', error: error, stackTrace: stackTrace);
      return const ImportOrphanScanResult(skipped: true);
    } finally {
      for (final anchor in anchors.reversed) {
        anchor.close();
      }
    }
  }

  ImportOrphanScanResult _skip(String reason) {
    AppLogger().warning('[Import] orphan scan skipped: $reason');
    return const ImportOrphanScanResult(skipped: true);
  }

  bool _currentDatabaseFile(String path, String db) =>
      path == db || path == '$db-wal' || path == '$db-shm' || path == '$db-journal';

  bool _databaseName(String path, String db) {
    if (_currentDatabaseFile(path, db)) return false;
    return RegExp(r'\.(db|sqlite|sqlite3)(\.(bak|old|backup))?$', caseSensitive: false)
        .hasMatch(p.basename(path));
  }
}

class _SnapshotReader implements MediaBasenameTreeReader {
  const _SnapshotReader(this.files);
  final List<String> files;

  @override
  Future<MediaBasenameTreeListing> enumerate(String imports) async =>
      MediaBasenameTreeListing(files: files, complete: true);
}
