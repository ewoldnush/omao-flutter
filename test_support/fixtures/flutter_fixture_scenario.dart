import 'flutter_fixture_slot.dart';

/// Flutter / widget 测试的独立真实数据场景注册表。
enum FlutterFixtureScenario {
  resonancePlayback(
    requiredSlots: [
      FlutterFixtureSlot.resonancePlaybackAudio,
      FlutterFixtureSlot.resonancePlaybackSubtitle,
    ],
    testPaths: [
      'test/real_fixtures/resonance/resonance_playback_real_fixture_test.dart',
    ],
    purpose: '真实音频、字幕经正式文件存储与共振 repository 导入',
  ),
  resonanceFormatAudio(
    requiredSlots: [
      FlutterFixtureSlot.resonanceFormatAudioMp3,
      FlutterFixtureSlot.resonanceFormatAudioFlac,
      FlutterFixtureSlot.resonanceFormatAudioWav,
      FlutterFixtureSlot.resonanceFormatAudioAac,
      FlutterFixtureSlot.resonanceFormatAudioM4a,
      FlutterFixtureSlot.resonanceFormatAudioOgg,
    ],
    testPaths: [
      'test/real_fixtures/resonance/resonance_audio_format_real_fixture_test.dart',
    ],
    purpose: '验证真实音频素材可通过导入前媒体内容校验',
  ),
  resonanceFormatVideo(
    requiredSlots: [
      FlutterFixtureSlot.resonanceFormatVideoMp4,
      FlutterFixtureSlot.resonanceFormatVideoMov,
      FlutterFixtureSlot.resonanceFormatVideoMkv,
      FlutterFixtureSlot.resonanceFormatVideoAvi,
    ],
    testPaths: [
      'test/real_fixtures/resonance/resonance_video_format_real_fixture_test.dart',
    ],
    purpose: '验证真实含音轨视频被导入流程识别为待抽取音轨的视频',
  ),
  resonanceFormatCoverJpeg(
    requiredSlots: [FlutterFixtureSlot.resonanceFormatCoverJpeg],
    testPaths: [
      'test/real_fixtures/resonance/resonance_image_format_real_fixture_test.dart',
    ],
    purpose: '验证真实 JPEG 封面图像被导入流程识别',
  ),
  resonanceFormatCoverPng(
    requiredSlots: [FlutterFixtureSlot.resonanceFormatCoverPng],
    testPaths: [
      'test/real_fixtures/resonance/resonance_image_format_real_fixture_test.dart',
    ],
    purpose: '验证真实 PNG 封面图像被导入流程识别',
  ),
  resonanceFormatCoverTiff(
    requiredSlots: [FlutterFixtureSlot.resonanceFormatCoverTiff],
    testPaths: [
      'test/real_fixtures/resonance/resonance_cover_tiff_format_real_fixture_test.dart',
    ],
    purpose: '验证真实 TIFF 封面图像被导入流程识别',
  ),
  resonanceFormatCoverGif(
    requiredSlots: [FlutterFixtureSlot.resonanceFormatCoverGif],
    testPaths: [
      'test/real_fixtures/resonance/resonance_cover_gif_format_real_fixture_test.dart',
    ],
    purpose: '验证真实 GIF 封面图像被导入流程识别',
  ),
  resonanceFormatCoverWebp(
    requiredSlots: [FlutterFixtureSlot.resonanceFormatCoverWebp],
    testPaths: [
      'test/real_fixtures/resonance/resonance_cover_webp_format_real_fixture_test.dart',
    ],
    purpose: '验证真实 WebP 封面图像被导入流程识别',
  ),
  resonanceFormatSubtitle(
    requiredSlots: [
      FlutterFixtureSlot.resonanceFormatSubtitleSrt,
      FlutterFixtureSlot.resonanceFormatSubtitleVtt,
      FlutterFixtureSlot.resonanceFormatSubtitleLrc,
      FlutterFixtureSlot.resonanceFormatSubtitleSub,
      FlutterFixtureSlot.resonanceFormatSubtitleStl,
    ],
    testPaths: [
      'test/real_fixtures/resonance/resonance_subtitle_format_real_fixture_test.dart',
    ],
    purpose: '验证真实字幕素材按声明格式解析出预期时间轴',
  ),
  resonanceFormatScript(
    requiredSlots: [FlutterFixtureSlot.resonanceFormatScriptPdf],
    testPaths: [
      'test/real_fixtures/resonance/resonance_script_format_real_fixture_test.dart',
    ],
    purpose: '验证真实 PDF 台本在导入预览中被识别并关联到同名音频',
  );

  const FlutterFixtureScenario({
    required this.requiredSlots,
    required this.testPaths,
    required this.purpose,
  });

  final List<FlutterFixtureSlot> requiredSlots;

  /// 此场景覆盖的真实 fixture 测试文件或目录，相对项目根目录。
  final List<String> testPaths;
  final String purpose;
  String get dataShape => requiredSlots.length == 1 ? '单文件' : '多文件';
}
