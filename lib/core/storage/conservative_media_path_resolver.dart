import 'dart:io';

import 'package:path/path.dart' as p;

enum MediaReferenceStatus { mapped, missing, ambiguous, uncertain }

enum FilenameComparison { equal, different, uncertain }

/// Implementations must use the actual volume's filename equality semantics.
typedef MediaFilenameComparator =
    FilenameComparison Function(String a, String b);

abstract interface class MediaBasenameMatcher {
  /// Returns the actual entry name, null for absence, and throws when unknown.
  Future<String?> matchInDirectory(String directory, String requested);
}

class MediaReferenceResolution {
  MediaReferenceResolution({
    required this.rawPath,
    required this.status,
    Iterable<String> candidates = const [],
    this.mappedPath,
    this.mayMigrate = false,
  }) : candidates = List.unmodifiable(candidates);

  final String rawPath;
  final MediaReferenceStatus status;
  final String? mappedPath;
  final List<String> candidates;
  final bool mayMigrate;
}

/// An index is only usable when it was built under the caller's maintenance
/// exclusion. It grants no file identity or deletion permission.
class MediaBasenameIndex {
  MediaBasenameIndex._(this.files, this.complete);
  final List<String> files;
  final bool complete;

  /// The caller holds the maintenance exclusion. The reader must enumerate
  /// through anchored directory handles without following links, and may only
  /// report complete after every directory has been enumerated successfully.
  static Future<MediaBasenameIndex> build(
    String imports, {
    MediaBasenameTreeReader? reader,
  }) async {
    if (!p.isAbsolute(imports) || reader == null) {
      return MediaBasenameIndex._(const [], false);
    }
    try {
      final listing = await reader.enumerate(imports);
      final files = <String>{};
      var complete = listing.complete;
      for (final path in listing.files) {
        if (!p.isAbsolute(path) ||
            !p.isWithin(imports, path) ||
            p.split(path).contains('..')) {
          complete = false;
        } else {
          files.add(path);
        }
      }
      return MediaBasenameIndex._(List.unmodifiable(files), complete);
    } catch (_) {
      return MediaBasenameIndex._(const [], false);
    }
  }
}

class MediaBasenameTreeListing {
  const MediaBasenameTreeListing({required this.files, required this.complete});
  final List<String> files;
  final bool complete;
}

abstract interface class MediaBasenameTreeReader {
  Future<MediaBasenameTreeListing> enumerate(String imports);
}

/// Conservative historical reference interpretation. A resolved path is not
/// an anchored file identity and must not be used as a deletion authority.
class ConservativeMediaPathResolver {
  ConservativeMediaPathResolver({
    required this.userRoot,
    required this.imports,
    required this.compareNames,
    this.index,
    this.matcher,
    Iterable<String> trustedOldImports = const [],
  }) : trustedOldImports = List.unmodifiable(trustedOldImports);

  final String userRoot;
  final String imports;
  final MediaFilenameComparator compareNames;
  final MediaBasenameIndex? index;
  final MediaBasenameMatcher? matcher;

  /// Each root must already have been authenticated as this user's old root.
  final List<String> trustedOldImports;

  Future<MediaReferenceResolution> resolve(String raw) async {
    MediaReferenceResolution uncertain([
      Iterable<String> candidates = const [],
    ]) => MediaReferenceResolution(
      rawPath: raw,
      status: MediaReferenceStatus.uncertain,
      candidates: candidates,
    );
    if (!p.isAbsolute(userRoot) ||
        !p.isAbsolute(imports) ||
        !p.isWithin(p.normalize(userRoot), p.normalize(imports)) ||
        raw.isEmpty ||
        raw.contains('\u0000') ||
        raw.contains('\\') ||
        RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:').hasMatch(raw) ||
        p.split(raw).contains('..')) {
      return uncertain();
    }
    if (!p.isAbsolute(raw) && p.split(raw).length == 1) {
      final snapshot = index;
      if (snapshot == null) return uncertain();
      final filesystemMatcher = matcher;
      if (filesystemMatcher != null) {
        final groups = <String, List<String>>{};
        for (final path in snapshot.files) {
          (groups[p.dirname(path)] ??= []).add(path);
        }
        final candidates = <String>[];
        var unknown = !snapshot.complete;
        for (final group in groups.entries) {
          try {
            final actual = await filesystemMatcher.matchInDirectory(
              group.key,
              raw,
            );
            if (actual == null) continue;
            final candidate = p.join(group.key, actual);
            if (!group.value.contains(candidate)) {
              unknown = true;
              candidates.addAll(group.value);
              candidates.add(candidate);
            } else {
              candidates.add(candidate);
            }
          } catch (_) {
            unknown = true;
            candidates.addAll(group.value);
          }
        }
        if (unknown) return uncertain(candidates.toSet());
        return MediaReferenceResolution(
          rawPath: raw,
          status:
              candidates.isEmpty
                  ? MediaReferenceStatus.missing
                  : candidates.length == 1
                  ? MediaReferenceStatus.mapped
                  : MediaReferenceStatus.ambiguous,
          mappedPath: candidates.length == 1 ? candidates.single : null,
          candidates: candidates,
        );
      }
      final candidates = <String>[];
      var unknownNames = false;
      for (final path in snapshot.files) {
        final result = compareNames(raw, p.basename(path));
        if (result != FilenameComparison.different) candidates.add(path);
        if (result == FilenameComparison.uncertain) unknownNames = true;
      }
      if (!snapshot.complete || unknownNames) return uncertain(candidates);
      return MediaReferenceResolution(
        rawPath: raw,
        status:
            candidates.isEmpty
                ? MediaReferenceStatus.missing
                : candidates.length == 1
                ? MediaReferenceStatus.mapped
                : MediaReferenceStatus.ambiguous,
        mappedPath: candidates.length == 1 ? candidates.single : null,
        candidates: candidates,
      );
    }

    String? mapped;
    final normalizedRoot = p.normalize(userRoot);
    final normalizedImports = p.normalize(imports);
    if (p.isAbsolute(raw)) {
      final normalized = p.normalize(raw);
      if (p.isWithin(normalizedRoot, normalized)) {
        mapped = normalized;
      } else {
        for (final oldRoot in trustedOldImports) {
          if (p.isAbsolute(oldRoot) &&
              p.isWithin(p.normalize(oldRoot), normalized)) {
            final suffix = p.relative(normalized, from: p.normalize(oldRoot));
            mapped = p.join(normalizedImports, suffix);
            break;
          }
        }
      }
    } else {
      final components = p.split(raw);
      mapped =
          components.first == 'imports' ||
                  components.first == 'avatars' ||
                  components.first == 'exports'
              ? p.join(normalizedRoot, raw)
              : p.join(normalizedImports, raw);
      mapped = p.normalize(mapped);
    }
    if (mapped == null || !p.isWithin(normalizedRoot, mapped)) {
      return uncertain();
    }

    var current = normalizedRoot;
    final parts = p.split(p.relative(mapped, from: normalizedRoot));
    try {
      for (var i = 0; i < parts.length; i++) {
        current = p.join(current, parts[i]);
        final type = await FileSystemEntity.type(current, followLinks: false);
        if (type == FileSystemEntityType.notFound) {
          // Dart's type lookup does not prove that an inaccessible component
          // is absent. Only an exhaustive name index can establish absence.
          return uncertain([mapped]);
        }
        if (type == FileSystemEntityType.link ||
            (i < parts.length - 1 && type != FileSystemEntityType.directory) ||
            (i == parts.length - 1 && type != FileSystemEntityType.file)) {
          return uncertain([mapped]);
        }
      }
    } on FileSystemException {
      return uncertain([mapped]);
    }
    return MediaReferenceResolution(
      rawPath: raw,
      status: MediaReferenceStatus.mapped,
      mappedPath: mapped,
      candidates: [mapped],
      // A pathname inspection alone cannot authorize migration while the
      // anchored platform identity backend is unavailable.
      mayMigrate: false,
    );
  }
}
