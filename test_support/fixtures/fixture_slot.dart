/// 测试代码可依赖的稳定外部媒体数据槽。
///
/// profile 只负责把槽绑定到本次运行的实际文件；测试代码始终引用这里的语义槽，
/// 不直接引用文件名或 URL。
enum FixtureSlot {
  resonancePlay02Audio,
  resonancePlay04Audio,
  resonancePlay07Audio,
  resonancePlay07Subtitle,
}

/// 一个数据槽不能被 profile 放松的固定要求。
class FixtureContract {
  const FixtureContract({required this.extensions, required this.description});

  final Set<String> extensions;
  final String description;
}

const fixtureContracts = <FixtureSlot, FixtureContract>{
  FixtureSlot.resonancePlay02Audio: FixtureContract(
    extensions: {'mp3', 'm4a', 'wav'},
    description: 'resonance.play.02 的可播放音频，时长不少于 30 秒',
  ),
  FixtureSlot.resonancePlay04Audio: FixtureContract(
    extensions: {'mp3', 'm4a', 'wav'},
    description: 'resonance.play.04 的可播放音频，时长不少于 30 秒',
  ),
  FixtureSlot.resonancePlay07Audio: FixtureContract(
    extensions: {'mp3', 'm4a', 'wav'},
    description: 'resonance.play.07 的可播放音频，须与其字幕槽对应',
  ),
  FixtureSlot.resonancePlay07Subtitle: FixtureContract(
    extensions: {'lrc'},
    description: 'resonance.play.07 的 UTF-8 LRC 字幕，须与音频槽对应',
  ),
};
