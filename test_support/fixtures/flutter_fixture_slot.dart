import 'fixture_slot.dart';

/// Flutter 测试独立拥有的真实数据槽；不得与 Patrol 槽共享注册表。
enum FlutterFixtureSlot { resonancePlaybackAudio, resonancePlaybackSubtitle }

const flutterFixtureContracts = <FlutterFixtureSlot, FixtureContract>{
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
};
