import 'fixture_slot.dart';

/// Flutter 测试独立拥有的真实数据槽；不得与 Patrol 槽共享注册表。
enum FlutterFixtureSlot {
  resonancePlaybackAudio,
  resonancePlaybackSubtitle,
  resonanceFormatAudioMp3,
  resonanceFormatAudioFlac,
  resonanceFormatAudioWav,
  resonanceFormatAudioAac,
  resonanceFormatAudioM4a,
  resonanceFormatAudioOgg,
  resonanceFormatVideoMp4,
  resonanceFormatVideoMov,
  resonanceFormatVideoMkv,
  resonanceFormatVideoAvi,
  resonanceFormatCoverJpeg,
  resonanceFormatCoverPng,
  resonanceFormatCoverTiff,
  resonanceFormatCoverGif,
  resonanceFormatCoverWebp,
  resonanceFormatSubtitleSrt,
  resonanceFormatSubtitleVtt,
  resonanceFormatSubtitleLrc,
  resonanceFormatSubtitleSub,
  resonanceFormatSubtitleStl,
  resonanceFormatScriptPdf,
}

final flutterFixtureContracts = <FlutterFixtureSlot, FixtureContract>{
  FlutterFixtureSlot.resonancePlaybackAudio: FixtureContract(
    extensions: {'mp3', 'm4a', 'wav'},
    description: '共振领域真实导入与播放准备使用的音频',
    expectedFields: [
      FixtureExpectedField(
        name: 'minimumDurationSeconds',
        description: '音频时长下限（秒）',
      ),
    ],
  ),
  FlutterFixtureSlot.resonancePlaybackSubtitle: FixtureContract(
    extensions: {'lrc'},
    description: '与共振测试音频关联的 UTF-8 LRC 字幕',
    expectedFields: [
      FixtureExpectedField(
        name: 'lines',
        description: '预期字幕文本数组',
        required: true,
      ),
      FixtureExpectedField(
        name: 'cues',
        description: '按时间点断言的 [{atMs, text}] 数组',
      ),
    ],
  ),
  FlutterFixtureSlot.resonanceFormatAudioMp3: _audioFormatContract('MP3'),
  FlutterFixtureSlot.resonanceFormatAudioFlac: _audioFormatContract('FLAC'),
  FlutterFixtureSlot.resonanceFormatAudioWav: _audioFormatContract('WAV'),
  FlutterFixtureSlot.resonanceFormatAudioAac: _audioFormatContract('AAC'),
  FlutterFixtureSlot.resonanceFormatAudioM4a: _audioFormatContract('M4A'),
  FlutterFixtureSlot.resonanceFormatAudioOgg: _audioFormatContract('Ogg'),
  FlutterFixtureSlot.resonanceFormatVideoMp4: _videoFormatContract('MP4'),
  FlutterFixtureSlot.resonanceFormatVideoMov: _videoFormatContract('MOV'),
  FlutterFixtureSlot.resonanceFormatVideoMkv: _videoFormatContract('MKV'),
  FlutterFixtureSlot.resonanceFormatVideoAvi: _videoFormatContract('AVI'),
  FlutterFixtureSlot.resonanceFormatCoverJpeg: _coverFormatContract('JPEG'),
  FlutterFixtureSlot.resonanceFormatCoverPng: _coverFormatContract('PNG'),
  FlutterFixtureSlot.resonanceFormatCoverTiff: _coverFormatContract('TIFF'),
  FlutterFixtureSlot.resonanceFormatCoverGif: _coverFormatContract('GIF'),
  FlutterFixtureSlot.resonanceFormatCoverWebp: _coverFormatContract('WebP'),
  FlutterFixtureSlot.resonanceFormatSubtitleSrt: _subtitleFormatContract('SRT'),
  FlutterFixtureSlot.resonanceFormatSubtitleVtt: _subtitleFormatContract(
    'WebVTT',
  ),
  FlutterFixtureSlot.resonanceFormatSubtitleLrc: _subtitleFormatContract('LRC'),
  FlutterFixtureSlot.resonanceFormatSubtitleSub: _subtitleFormatContract(
    'Micro DVD',
  ),
  FlutterFixtureSlot.resonanceFormatSubtitleStl: _subtitleFormatContract(
    'Spruce STL',
  ),
  FlutterFixtureSlot.resonanceFormatScriptPdf: FixtureContract(
    extensions: {'pdf'},
    description: '真实 PDF 台本文件',
    expectedFields: const [],
  ),
};

FixtureContract _audioFormatContract(String format) => FixtureContract(
  extensions: {format.toLowerCase()},
  description: '真实 $format 音频文件',
  expectedFields: const [],
);

FixtureContract _videoFormatContract(String format) => FixtureContract(
  extensions: {format.toLowerCase()},
  description: '含音轨、供原生抽取的真实 $format 视频文件',
  expectedFields: const [],
);

FixtureContract _coverFormatContract(String format) => FixtureContract(
  extensions: format == 'JPEG' ? {'jpeg', 'jpg'} : {format.toLowerCase()},
  description: '真实 $format 封面图像',
  expectedFields: const [],
);

FixtureContract _subtitleFormatContract(String format) => FixtureContract(
  extensions: {_subtitleExtensionFor(format)},
  description: '真实 $format 字幕文件',
  expectedFields: const [
    FixtureExpectedField(
      name: 'lines',
      description: '预期解析出的字幕文本数组',
      required: true,
    ),
    FixtureExpectedField(
      name: 'cues',
      description: '按时间点断言的 [{atMs, text}] 数组',
      required: true,
    ),
  ],
);

String _subtitleExtensionFor(String format) => switch (format) {
  'WebVTT' => 'vtt',
  'Micro DVD' => 'sub',
  'Spruce STL' => 'stl',
  _ => format.toLowerCase(),
};
