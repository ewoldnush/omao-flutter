/// ZIP 导入后手动封面匹配相关模型。
library;

class ImportCoverImageItem {
  const ImportCoverImageItem({
    required this.id,
    required this.path,
  });

  /// 封面唯一标识（使用解压后的绝对路径）。
  final String id;
  final String path;
}

class ImportCoverMatchEntry {
  const ImportCoverMatchEntry({
    required this.entryId,
    required this.title,
    this.artist,
  });

  final int entryId;
  final String title;
  final String? artist;

  String get displayArtist {
    final value = artist?.trim();
    if (value == null || value.isEmpty) {
      return 'Unknown Artist';
    }
    return value;
  }
}
