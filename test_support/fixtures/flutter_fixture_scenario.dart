import 'flutter_fixture_slot.dart';

/// Flutter / widget 测试的独立真实数据场景注册表。
enum FlutterFixtureScenario {
  resonancePlayback(
    requiredSlots: [
      FlutterFixtureSlot.resonancePlaybackAudio,
      FlutterFixtureSlot.resonancePlaybackSubtitle,
    ],
    testPaths: ['test/real_fixtures/resonance'],
    purpose: '真实音频、字幕经正式文件存储与共振 repository 导入',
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
