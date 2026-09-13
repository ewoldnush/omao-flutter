import 'fixture_slot.dart';

/// 测试清单中需要外部 fixture 的场景。
///
/// 此注册表是 [docs/测试Fixture协议.md] 的可执行镜像。测试通过场景请求数据，
/// profile 只能替换槽对应的实际文件，不能改变某测试需要哪些数据类型。
enum FixtureScenario {
  /// 单文件：真实音频起播与播放/暂停。
  resonancePlay02(
    caseIds: ['resonance.play.02'],
    requiredSlots: [FixtureSlot.resonancePlay02Audio],
  ),

  /// 单文件：真实音频的进度拖动。
  resonancePlay04(
    caseIds: ['resonance.play.04'],
    requiredSlots: [FixtureSlot.resonancePlay04Audio],
  ),

  /// 多文件：真实音频和其对应 LRC 被一起导入，验证字幕展示。
  resonancePlay07(
    caseIds: ['resonance.play.07'],
    requiredSlots: [
      FixtureSlot.resonancePlay07Audio,
      FixtureSlot.resonancePlay07Subtitle,
    ],
  );

  const FixtureScenario({required this.caseIds, required this.requiredSlots});

  /// 对应测试清单中的稳定用例 ID。
  final List<String> caseIds;

  /// 本场景必须由 profile 提供的全部数据槽。
  final List<FixtureSlot> requiredSlots;
}
