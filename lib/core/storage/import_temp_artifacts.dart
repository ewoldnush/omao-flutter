import 'dart:io';

import 'package:path/path.dart' as p;

/// 导入流程产生的临时文件命名约定与路径判定。
///
/// 所有可清理的导入临时数据应落在 app temp/cache 下，且目录名符合
/// [zipExtractPrefix] / [coverStagingPrefix]，便于导入完成与冷启动扫描删除。
class ImportTempArtifacts {
  ImportTempArtifacts._();

  static const zipExtractPrefix = 'omao_zip_';
  static const coverStagingPrefix = 'omao_cover_staging_';
  static const filePickerDirName = 'file_picker';

  /// 是否为导入解压临时目录（`Directory.systemTemp.createTemp` 生成）。
  static bool isZipExtractDirectory(String path) {
    return p.basename(path).toLowerCase().startsWith(zipExtractPrefix);
  }

  /// 是否为封面匹配暂存目录（仅含少量封面图，导入完成后会话结束即删）。
  static bool isCoverStagingDirectory(String path) {
    return p.basename(path).toLowerCase().startsWith(coverStagingPrefix);
  }

  /// 冷启动扫描：temp 根目录下需整目录删除的目标。
  static bool isStartupTempDirectoryTarget(String path) {
    return isZipExtractDirectory(path) || isCoverStagingDirectory(path);
  }

  /// 冷启动扫描：temp 根目录下需删除的临时导出 ZIP。
  static bool isStartupExportZipTarget(String path) {
    final basename = p.basename(path).toLowerCase();
    return basename.startsWith('omao_') && basename.endsWith('.zip');
  }

  /// FilePicker 复制到 app cache 的 ZIP/文件，导入完成后可删。
  static bool isDeletableCachedArchive(String archivePath) {
    final normalizedPath = p.normalize(archivePath).toLowerCase();
    final normalizedTempDir =
        p.normalize(Directory.systemTemp.path).toLowerCase();

    if (!normalizedPath.endsWith('.zip')) {
      return false;
    }

    if (normalizedPath.startsWith(normalizedTempDir)) {
      return true;
    }

    return normalizedPath.contains(filePickerDirName) ||
        normalizedPath.contains('${p.separator}cache${p.separator}') ||
        normalizedPath.contains('${p.separator}tmp${p.separator}');
  }

  /// 导入过程中从 temp 挪到 imports 目录时优先 rename，避免双倍占用。
  static bool isUnderManagedImportTemp(String filePath) {
    final normalized = p.normalize(filePath).toLowerCase();
    final parentDir = p.normalize(p.dirname(normalized));

    if (isZipExtractDirectory(parentDir) ||
        isCoverStagingDirectory(parentDir)) {
      return true;
    }

    final normalizedTempDir =
        p.normalize(Directory.systemTemp.path).toLowerCase();
    if (normalized.startsWith(normalizedTempDir)) {
      return true;
    }

    return normalized.contains(filePickerDirName) ||
        normalized.contains('${p.separator}cache${p.separator}') ||
        normalized.contains('${p.separator}tmp${p.separator}');
  }

  static String filePickerDirectoryUnder(Directory baseDir) {
    return p.join(baseDir.path, filePickerDirName);
  }
}
