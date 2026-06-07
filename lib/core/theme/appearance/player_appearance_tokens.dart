import 'package:flutter/material.dart';

/// Player 模块语义色 Token。
/// 亮色与现有 Resonance / Player 页面背景一致；暗色参考 [ControllerAppearanceTokens.dark] 页背景。
@immutable
class PlayerAppearanceTokens {
  const PlayerAppearanceTokens({
    required this.scaffoldBackground,
    required this.pageBackgroundBase,
    required this.pageBackgroundGradientTop,
    required this.pageBackgroundGradientBottom,
    required this.radialLightOpacity,
    required this.resonanceContentGradientBottom,
    required this.resonanceContentGradientTop,
    required this.miniPlayerFadeMaskColor,
    required this.listItemMoreIconColor,
    required this.discAsset,
    required this.tonearmAsset,
    required this.miniPlayerIdleBackground,
    required this.sheetBackground,
    required this.sheetOptionCardBackground,
    required this.sheetPrimaryText,
    required this.sheetActionIconColor,
  });

  final Color scaffoldBackground;

  /// [_buildBackground] 底层纯色（ColoredBox）。
  final Color pageBackgroundBase;

  /// [_buildBackground] 顶部渐变区上/下色（~70% 透明度写法 0xB3）。
  final Color pageBackgroundGradientTop;
  final Color pageBackgroundGradientBottom;

  /// [_buildBackground] radial 光晕叠加强度。
  final double radialLightOpacity;

  /// [ResonanceScreen] 列表区背景渐变下/上色（begin: bottom → top）。
  final Color resonanceContentGradientBottom;
  final Color resonanceContentGradientTop;

  /// [ResonanceScreen] MiniPlayer 上方渐隐遮罩色。
  final Color miniPlayerFadeMaskColor;

  /// [AudioEntryTile] / [CollectionCard] 列表项右侧更多按钮色。
  final Color listItemMoreIconColor;

  /// [PlayerScreen] 唱片图资源。
  final String discAsset;

  /// [PlayerScreen] 唱臂图资源。
  final String tonearmAsset;

  /// [MiniPlayerBar] 无播放时的背景色。
  final Color miniPlayerIdleBackground;

  /// [AudioEntryActionSheet] / [SubtitleCoverImportSheet] 弹框背景。
  final Color sheetBackground;

  /// [SubtitleCoverImportSheet] 选项卡片背景。
  final Color sheetOptionCardBackground;

  /// 弹框主文案色。
  final Color sheetPrimaryText;

  /// 弹框列表项图标色。
  final Color sheetActionIconColor;

  static const light = PlayerAppearanceTokens(
    scaffoldBackground: Color(0xFFEAEAEA),
    pageBackgroundBase: Color(0xFFEAEAEA),
    pageBackgroundGradientTop: Color(0xB3634E83),
    pageBackgroundGradientBottom: Color(0xB3EAEAEA),
    radialLightOpacity: 0.75,
    resonanceContentGradientBottom: Color(0x4DEAEAEA),
    resonanceContentGradientTop: Color(0x4DE5DCE8),
    miniPlayerFadeMaskColor: Color(0xFFEAEAEA),
    listItemMoreIconColor: Color(0xFFFFFFFF),
    discAsset: 'assets/figma/player/disc.png',
    tonearmAsset: 'assets/figma/player/tonearm.png',
    miniPlayerIdleBackground: Color(0xFFC0C0C0),
    sheetBackground: Color(0xFFFFFFFF),
    sheetOptionCardBackground: Color(0xFFF5F5F5),
    sheetPrimaryText: Color(0xFF1C1B1F),
    sheetActionIconColor: Color(0xFF49454F),
  );

  /// 暗色：#181818 底 + #48375A → #181818 渐变（与 Controller 页背景一致）。
  static const dark = PlayerAppearanceTokens(
    scaffoldBackground: Color(0xFF181818),
    pageBackgroundBase: Color(0xFF181818),
    pageBackgroundGradientTop: Color(0xB348375A),
    pageBackgroundGradientBottom: Color(0xB3181818),
    radialLightOpacity: 0.75,
    resonanceContentGradientBottom: Color(0xFF181818),
    resonanceContentGradientTop: Color(0xFFA695B4),
    miniPlayerFadeMaskColor: Color(0xFF181818),
    listItemMoreIconColor: Color(0xFFB7A9E5),
    discAsset: 'assets/figma/player/disc_dark.png',
    tonearmAsset: 'assets/figma/player/tonearm_dark.png',
    miniPlayerIdleBackground: Color(0xFF242424),
    sheetBackground: Color(0xFF242428),
    sheetOptionCardBackground: Color(0xFF2E2E33),
    sheetPrimaryText: Color(0xEBFFFFFF),
    sheetActionIconColor: Color(0xEBFFFFFF),
  );
}
