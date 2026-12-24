import 'package:path/path.dart' as p;

import 'anchored_file_system.dart';
import 'resource_identity.dart';

/// Anchors an existing regular file under a trusted user root. A path-only
/// lookup never turns a missing or unverified object into a deletion permit.
class AnchoredResourceIdentityBackend implements ResourceIdentityBackend {
  AnchoredResourceIdentityBackend({
    required this.userRoot,
    required this.fileSystem,
  });

  final String userRoot;
  final AnchoredFileSystem fileSystem;

  @override
  Future<ResourceIdentityResult> open(String path) async {
    if (!p.isAbsolute(userRoot) ||
        !p.isAbsolute(path) ||
        p.split(path).contains('..') ||
        !p.isWithin(userRoot, path)) {
      return const ResourceIdentityResult(ResourceIdentityStatus.uncertain);
    }
    AnchoredPath? current;
    try {
      current = fileSystem.openRoot(userRoot);
      final root = UserRootScopeKey((current.device, current.inode));
      final components = p.split(p.relative(path, from: userRoot));
      if (components.isEmpty) throw const AnchoredFileSystemUnavailable();
      for (var i = 0; i < components.length; i++) {
        final next = current!.openChild(
          components[i],
          directory: i < components.length - 1,
        );
        current.close();
        current = next;
      }
      if (!current!.revalidate()) throw const AnchoredFileSystemUnavailable();
      final anchor = _IdentityAnchor(
        path: current,
        objectKey: FileObjectKey(
          root: root,
          volume: current.device,
          object: current.inode,
        ),
        entryKey: DirectoryEntryKey(
          root: root,
          parent: current.parentInode,
          actualName: components.last,
        ),
      );
      current = null;
      return ResourceIdentityResult(
        ResourceIdentityStatus.confirmed,
        anchor: anchor,
      );
    } catch (_) {
      current?.close();
      return const ResourceIdentityResult(ResourceIdentityStatus.uncertain);
    }
  }
}

class _IdentityAnchor implements ResourceIdentityAnchor {
  _IdentityAnchor({
    required this.path,
    required this.objectKey,
    required this.entryKey,
  });
  final AnchoredPath path;
  @override
  final FileObjectKey objectKey;
  @override
  final DirectoryEntryKey entryKey;
  bool _closed = false;

  @override
  Future<bool> revalidate() async => !_closed && path.revalidate();

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    path.close();
  }
}
