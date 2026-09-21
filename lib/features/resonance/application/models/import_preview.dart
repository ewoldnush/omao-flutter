import 'package:path/path.dart' as p;

enum ImportSourceType { files, zip }

enum ImportPreviewItemType {
  audio,
  video,
  subtitle,
  cover,
  script,
  signal,
  unsupported,
}

class ImportPreviewItem {
  const ImportPreviewItem({
    required this.path,
    required this.name,
    required this.type,
    required this.selected,
    required this.selectable,
    this.matchedTo,
  });

  final String path;
  final String name;
  final ImportPreviewItemType type;
  final bool selected;
  final bool selectable;

  /// For subtitle/cover/script items: the name of the media file they matched to.
  final String? matchedTo;

  bool get isMedia =>
      type == ImportPreviewItemType.audio ||
      type == ImportPreviewItemType.video;

  String get basename => p.basename(path);

  ImportPreviewItem copyWith({
    String? path,
    String? name,
    ImportPreviewItemType? type,
    bool? selected,
    bool? selectable,
    String? matchedTo,
  }) {
    return ImportPreviewItem(
      path: path ?? this.path,
      name: name ?? this.name,
      type: type ?? this.type,
      selected: selected ?? this.selected,
      selectable: selectable ?? this.selectable,
      matchedTo: matchedTo ?? this.matchedTo,
    );
  }
}

class ImportPreview {
  const ImportPreview({
    required this.sourceType,
    required this.items,
    this.archivePath,
    this.extractedDir,
    this.requiresZipPassword = false,
  });

  final ImportSourceType sourceType;
  final List<ImportPreviewItem> items;
  final String? archivePath;
  final String? extractedDir;

  /// ZIP 中至少有一个可展示条目带加密标志。
  ///
  /// 此标志仅来自中央目录扫描，不表示已完成密码正确性校验。
  final bool requiresZipPassword;

  List<ImportPreviewItem> get selectedItems =>
      items.where((item) => item.selected && item.selectable).toList();

  List<ImportPreviewItem> get selectedMediaItems =>
      selectedItems.where((item) => item.isMedia).toList();

  List<String> get selectedPaths =>
      selectedItems.map((item) => item.path).toList(growable: false);

  int get selectedCount => selectedItems.length;

  int get selectedMediaCount => selectedMediaItems.length;

  int get totalSelectableCount => items.where((item) => item.selectable).length;

  bool get hasSelectedMedia => selectedMediaCount > 0;

  ImportPreview copyWith({
    ImportSourceType? sourceType,
    List<ImportPreviewItem>? items,
    String? archivePath,
    String? extractedDir,
    bool? requiresZipPassword,
  }) {
    return ImportPreview(
      sourceType: sourceType ?? this.sourceType,
      items: items ?? this.items,
      archivePath: archivePath ?? this.archivePath,
      extractedDir: extractedDir ?? this.extractedDir,
      requiresZipPassword: requiresZipPassword ?? this.requiresZipPassword,
    );
  }
}
