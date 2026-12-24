/// Opaque keys are issued by the platform identity owner and are meaningful
/// only while the corresponding root and object anchors are retained.
class UserRootScopeKey {
  const UserRootScopeKey(this.value);
  final Object value;

  @override
  bool operator ==(Object other) =>
      other is UserRootScopeKey && other.value == value;
  @override
  int get hashCode => value.hashCode;
}

class FileObjectKey {
  const FileObjectKey({
    required this.root,
    required this.volume,
    required this.object,
  });
  final UserRootScopeKey root;
  final Object volume;
  final Object object;

  @override
  bool operator ==(Object other) =>
      other is FileObjectKey &&
      other.root == root &&
      other.volume == volume &&
      other.object == object;
  @override
  int get hashCode => Object.hash(root, volume, object);
}

class DirectoryEntryKey {
  const DirectoryEntryKey({
    required this.root,
    required this.parent,
    required this.actualName,
  });
  final UserRootScopeKey root;
  final Object parent;
  final String actualName;

  @override
  bool operator ==(Object other) =>
      other is DirectoryEntryKey &&
      other.root == root &&
      other.parent == parent &&
      other.actualName == actualName;
  @override
  int get hashCode => Object.hash(root, parent, actualName);
}

/// The implementation keeps root, parent and target handles alive; it must not
/// replace them with a path, or with inode numbers saved after closing handles.
abstract interface class ResourceIdentityAnchor {
  FileObjectKey get objectKey;
  DirectoryEntryKey get entryKey;
  Future<bool> revalidate();
  Future<void> close();
}

enum ResourceIdentityStatus { confirmed, missing, ambiguous, uncertain }

class ResourceIdentityResult {
  const ResourceIdentityResult(this.status, {this.anchor});
  final ResourceIdentityStatus status;
  final ResourceIdentityAnchor? anchor;
}

/// Platform implementation must verify each component without following links
/// and bind the name, parent and target to retained operating system handles.
abstract interface class ResourceIdentityBackend {
  Future<ResourceIdentityResult> open(String path);
}

/// Fail-closed default until the platform can provide anchored identities.
class UnavailableResourceIdentityBackend implements ResourceIdentityBackend {
  const UnavailableResourceIdentityBackend();

  @override
  Future<ResourceIdentityResult> open(String path) async =>
      const ResourceIdentityResult(ResourceIdentityStatus.uncertain);
}
