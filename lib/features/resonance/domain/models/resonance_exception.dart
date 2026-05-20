import '../../../../core/error/omao_exception.dart';

enum ResonanceErrorCode {
  // Import
  noFilesSelected,
  notSameDirectory,
  noMediaSelected,
  noImportSelection,
  zipPasswordRequired,
  zipPasswordWrong,
  zipEmpty,
  zipTooLarge,
  fileNameConflict,

  // Playback
  emptyAudioPath,
  audioLoadFailed,
  audioParseError,
  audioUnplayable,

  // Export
  mediaNotFound,
  exportFailed,
  noEntriesForExport,

  // Media validation
  mediaFileNotExist,
  mediaFileEmpty,
  mediaNoExtension,
  mediaUnsupportedFormat,
  mediaContentMismatch,
  mediaNotPlayable,

  // Subtitle
  subtitleEmpty,
  subtitleFormatUnsupported,
  subtitleParseFailed,
  subtitleContentEmpty,
  subtitleFileUnreadable,
  subtitleFileNoName,

  // Passthrough
  serverMessage,
}

class ResonanceException extends OmaoException {
  final ResonanceErrorCode code;

  const ResonanceException({
    required this.code,
    required super.message,
  });

  @override
  String get displayMessage => switch (code) {
    ResonanceErrorCode.noFilesSelected => '未选择任何文件',
    ResonanceErrorCode.notSameDirectory => '仅支持选择同一级目录中的文件',
    ResonanceErrorCode.noMediaSelected => '请至少选择一个音频或视频文件',
    ResonanceErrorCode.noImportSelection => '请先选择需要导入的文件',
    ResonanceErrorCode.zipPasswordRequired =>
      '该压缩包可能有密码保护，请输入密码后重试',
    ResonanceErrorCode.zipPasswordWrong =>
      '密码错误或压缩包损坏，请检查密码后重试',
    ResonanceErrorCode.zipEmpty => '压缩包为空或密码错误',
    ResonanceErrorCode.zipTooLarge => message,
    ResonanceErrorCode.fileNameConflict => message,
    ResonanceErrorCode.emptyAudioPath => '音频路径为空',
    ResonanceErrorCode.audioLoadFailed => message,
    ResonanceErrorCode.audioParseError => message,
    ResonanceErrorCode.audioUnplayable => '当前音频无法播放，请检查文件格式后重试',
    ResonanceErrorCode.mediaNotFound => '媒体文件不存在',
    ResonanceErrorCode.exportFailed => '压缩导出文件失败',
    ResonanceErrorCode.noEntriesForExport => '没有可导出的音频',
    ResonanceErrorCode.mediaFileNotExist => message,
    ResonanceErrorCode.mediaFileEmpty => message,
    ResonanceErrorCode.mediaNoExtension => message,
    ResonanceErrorCode.mediaUnsupportedFormat => message,
    ResonanceErrorCode.mediaContentMismatch => message,
    ResonanceErrorCode.mediaNotPlayable => '文件内容不是可播放音频，请重新导入媒体文件',
    ResonanceErrorCode.subtitleEmpty => '字幕文件为空',
    ResonanceErrorCode.subtitleFormatUnsupported => message,
    ResonanceErrorCode.subtitleParseFailed => '字幕解析失败，请检查字幕格式或编码',
    ResonanceErrorCode.subtitleContentEmpty => '字幕内容为空或格式不受支持',
    ResonanceErrorCode.subtitleFileUnreadable => message,
    ResonanceErrorCode.subtitleFileNoName => '所选文件缺少文件名',
    ResonanceErrorCode.serverMessage => message,
  };
}
