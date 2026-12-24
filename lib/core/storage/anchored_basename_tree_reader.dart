import 'package:path/path.dart' as p;

import 'anchored_file_system.dart';
import 'conservative_media_path_resolver.dart';

/// The owner must hold user-wide maintenance exclusion for the entire scan.
class AnchoredBasenameTreeReader implements MediaBasenameTreeReader {
  AnchoredBasenameTreeReader({
    required this.userRoot,
    required this.fileSystem,
    this.entryBudget = 100000,
    this.isCancelled,
    this.nameSemanticsConfirmed = false,
  });

  final String userRoot;
  final AnchoredFileSystem fileSystem;
  final int entryBudget;
  final bool Function()? isCancelled;

  /// Set only after the platform confirms filename equality for this volume.
  final bool nameSemanticsConfirmed;

  @override
  Future<MediaBasenameTreeListing> enumerate(String imports) async {
    final files = <String>[];
    var complete = nameSemanticsConfirmed;
    var visited = 0;
    AnchoredPath? current;
    try {
      if (entryBudget <= 0 ||
          !p.isAbsolute(imports) ||
          !p.isWithin(userRoot, imports) ||
          p.split(imports).contains('..')) {
        return const MediaBasenameTreeListing(files: [], complete: false);
      }
      current = fileSystem.openRoot(userRoot);
      for (final component in p.split(p.relative(imports, from: userRoot))) {
        final next = current!.openChild(component, directory: true);
        current.close();
        current = next;
      }

      void visit(AnchoredPath directory) {
        AnchoredDirectoryCursor? cursor;
        try {
          cursor = directory.readDirectory();
          while (true) {
            if ((isCancelled?.call() ?? false) || visited >= entryBudget) {
              complete = false;
              return;
            }
            final entry = cursor.next();
            if (entry == null) return;
            visited++;
            if (entry.type == AnchoredEntryType.unsupported) {
              complete = false;
              continue;
            }
            AnchoredPath? child;
            try {
              child = directory.openChild(
                entry.name,
                directory: entry.type == AnchoredEntryType.directory,
              );
              if (entry.type == AnchoredEntryType.directory) {
                visit(child);
              } else {
                files.add(child.path);
              }
            } catch (_) {
              complete = false;
            } finally {
              child?.close();
            }
          }
        } catch (_) {
          complete = false;
        } finally {
          cursor?.close();
        }
      }

      visit(current!);
    } catch (_) {
      complete = false;
    } finally {
      current?.close();
    }
    return MediaBasenameTreeListing(
      files: List.unmodifiable(files),
      complete: complete,
    );
  }
}
