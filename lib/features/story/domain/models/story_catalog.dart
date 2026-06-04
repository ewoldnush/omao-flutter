/// 剧情目录（命运航线）
///
/// 需求文档 v2-剧情模块0213.md 第 2.1 节：剧情选择页。
/// 数据本地硬编码，进度/解锁状态结合后端 /story/progress 动态判断。
library;

class StoryCatalogEntry {
  const StoryCatalogEntry({
    required this.storyId,
    required this.unityStoryId,
    required this.characterId,
    required this.sceneId,
    required this.chapter,
    required this.subIndex,
    required this.title,
    required this.subtitle,
    required this.permission,
  });

  /// 后端 / Unity 使用的 storyId，对应 motion/蓝牙信号命名空间
  final String storyId;

  /// Unity Luban TbGameStory 表的 int 主键
  final int unityStoryId;

  /// Unity 角色 id（Live2D 模型）
  final String characterId;

  /// Unity 场景 id
  final String sceneId;

  /// 章节号（如 1）
  final int chapter;

  /// 章节内顺序（1-6）
  final int subIndex;

  /// 卡片标题
  final String title;

  /// 副标题 / 角色名
  final String subtitle;

  /// 对应的权限码（用于 permissions 下发 Unity）
  final String permission;

  /// 展示用编号，如 "1-1"
  String get label => '$chapter-$subIndex';
}

class StoryCatalog {
  const StoryCatalog._();

  /// 1-1 ~ 1-6 的 6 个剧情。
  /// 角色映射参考需求文档 3.1 节：
  ///   orven: 1-1, 1-2
  ///   solan: 1-3, 1-4
  ///   varyn: 1-5, 1-6
  static const entries = <StoryCatalogEntry>[
    StoryCatalogEntry(
      storyId: 'ch01_v0_stage_sec01',
      unityStoryId: 1,
      characterId: 'doctorOrven',
      sceneId: 'BattleScene',
      chapter: 1,
      subIndex: 1,
      title: '初遇',
      subtitle: 'Orven · 1-1',
      permission: 'PAGE_STORY_ORVEN_1_1',
    ),
    StoryCatalogEntry(
      storyId: 'ch01_v0_stage_sec02',
      unityStoryId: 2,
      characterId: 'doctorOrven',
      sceneId: 'BattleScene',
      chapter: 1,
      subIndex: 2,
      title: '深夜',
      subtitle: 'Orven · 1-2',
      permission: 'PAGE_STORY_ORVEN_1_2',
    ),
    StoryCatalogEntry(
      storyId: 'ch02_v0_stage_sec01',
      unityStoryId: 3,
      characterId: 'doctorSolan',
      sceneId: 'BattleScene',
      chapter: 1,
      subIndex: 3,
      title: '试探',
      subtitle: 'Solan · 1-3',
      permission: 'PAGE_STORY_SOLAN_1_3',
    ),
    StoryCatalogEntry(
      storyId: 'ch02_v0_stage_sec02',
      unityStoryId: 4,
      characterId: 'doctorSolan',
      sceneId: 'BattleScene',
      chapter: 1,
      subIndex: 4,
      title: '共舞',
      subtitle: 'Solan · 1-4',
      permission: 'PAGE_STORY_SOLAN_1_4',
    ),
    StoryCatalogEntry(
      storyId: 'ch03_v0_stage_sec01',
      unityStoryId: 5,
      characterId: 'doctorVaryn',
      sceneId: 'BattleScene',
      chapter: 1,
      subIndex: 5,
      title: '羁绊',
      subtitle: 'Varyn · 1-5',
      permission: 'PAGE_STORY_VARYN_1_5',
    ),
    StoryCatalogEntry(
      storyId: 'ch03_v0_stage_sec02',
      unityStoryId: 6,
      characterId: 'doctorVaryn',
      sceneId: 'BattleScene',
      chapter: 1,
      subIndex: 6,
      title: '归航',
      subtitle: 'Varyn · 1-6',
      permission: 'PAGE_STORY_VARYN_1_6',
    ),
  ];
}
