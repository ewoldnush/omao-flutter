import 'package:path/path.dart' as p;

import 'anchored_file_system.dart';
import 'conservative_media_path_resolver.dart';

/// Asks the filesystem to resolve each basename in its anchored parent.
class AnchoredBasenameMatcher implements MediaBasenameMatcher {
  AnchoredBasenameMatcher({required this.userRoot, required this.fileSystem});
  final String userRoot;
  final AnchoredFileSystem fileSystem;

  @override
  Future<String?> matchInDirectory(String directory, String requested) async {
    if (!p.isAbsolute(directory) ||
        !p.isWithin(userRoot, directory) ||
        p.split(directory).contains('..')) {
      throw const AnchoredFileSystemUnavailable();
    }
    var current = fileSystem.openRoot(userRoot);
    try {
      for (final component in p.split(p.relative(directory, from: userRoot))) {
        final next = current.openChild(component, directory: true);
        current.close();
        current = next;
      }
      return current.matchFileName(requested);
    } finally {
      current.close();
    }
  }
}
