import 'fixture_slot.dart';

/// 测试清单中需要外部 fixture 的场景。
///
/// 此注册表是 fixture 协议的唯一事实源。文档的场景/槽表由它自动生成；测试通过
/// 场景请求数据，profile 只能替换槽对应的实际文件，不能改变所需数据类型。
enum PatrolFixtureScenario {
  /// 单文件：真实音频起播与播放/暂停。
  resonancePlay02(
    caseIds: ['resonance.play.02'],
    requiredSlots: [PatrolFixtureSlot.resonancePlay02Audio],
    purpose: '真实音频起播、播放/暂停与播放位置推进',
  ),

  /// 单文件：真实音频的进度拖动。
  resonancePlay04(
    caseIds: ['resonance.play.04'],
    requiredSlots: [PatrolFixtureSlot.resonancePlay04Audio],
    purpose: '真实音频播放时的进度拖动',
  ),

  /// 多文件：真实音频和其对应 LRC 被一起导入，验证字幕展示。
  resonancePlay07(
    caseIds: ['resonance.play.07'],
    requiredSlots: [
      PatrolFixtureSlot.resonancePlay07Audio,
      PatrolFixtureSlot.resonancePlay07Subtitle,
    ],
    purpose: '同时导入音频与字幕，验证字幕关联和播放页字幕显示',
  );

  const PatrolFixtureScenario({
    required this.caseIds,
    required this.requiredSlots,
    required this.purpose,
  });

  /// 对应测试清单中的稳定用例 ID。
  final List<String> caseIds;

  /// 本场景必须由 profile 提供的全部数据槽。
  final List<PatrolFixtureSlot> requiredSlots;

  /// 面向数据维护者的测试目的说明，会生成到协议文档。
  final String purpose;

  String get dataShape => requiredSlots.length == 1 ? '单文件' : '多文件';
}
