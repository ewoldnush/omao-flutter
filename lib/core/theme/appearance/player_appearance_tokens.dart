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
    required this.sheetTopPrimaryText,
    required this.sheetActionIconColor,
    required this.secondarySheetBackground,
    required this.devicePanelCardBackground,
    required this.deviceConnectButtonBackground,
    required this.sliderActiveTrackColor,
    required this.sliderInactiveTrackColor,
    required this.presetRowTextColor,
    required this.secondaryTextColor,
    required this.repeatModeSelectedIconColor,
    required this.repeatModeUnselectedIconColor,
    required this.switchOpenAsset,
    required this.switchCloseAsset,
    required this.listItemTitleUnselectedColor,
    required this.listItemSubtitleUnselectedColor,
    required this.timerWheelUnselectedTextColor,
    required this.sheetCancelButtonBackground,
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

  /// 弹框主顶部短线颜色
  final Color sheetTopPrimaryText;

  /// 弹框列表项图标色。
  final Color sheetActionIconColor;

  /// [PlaySettingDialog] / 设备控制面板等淡灰底弹层背景。
  final Color secondarySheetBackground;

  /// [PlayerScreen] 设备面板内卡片背景。
  final Color devicePanelCardBackground;

  /// [PlayerScreen] 底部「连接设备」按钮暗色纯色底（亮色仍用渐变）。
  final Color deviceConnectButtonBackground;

  /// [PlayerScreen] 强度 Slider 轨道色。
  final Color sliderActiveTrackColor;
  final Color sliderInactiveTrackColor;

  /// [PlayerScreen] 预设选择行文案色。
  final Color presetRowTextColor;

  /// 次级说明文案 / 未选中图标色。
  final Color secondaryTextColor;

  /// [PlaySettingDialog] 播放模式选中/未选中图标色。
  final Color repeatModeSelectedIconColor;
  final Color repeatModeUnselectedIconColor;

  /// [PlaySettingDialog] 定时开关图标资源。
  final String switchOpenAsset;
  final String switchCloseAsset;

  /// [AudioEntryTile] 未选中/非当前播放标题色。
  final Color listItemTitleUnselectedColor;

  /// [AudioEntryTile] 未选中/非当前播放副标题色。
  final Color listItemSubtitleUnselectedColor;

  /// [CustomTimerDialog] 滚轮未选中数字色。
  final Color timerWheelUnselectedTextColor;

  /// [CustomTimerDialog] 取消按钮背景（对齐 Controller 波形编辑取消按钮）。
  final Color sheetCancelButtonBackground;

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
    sheetTopPrimaryText: Color(0xFFDBD4EE),
    sheetActionIconColor: Color(0xFF49454F),
    secondarySheetBackground: Color(0xFFF5F5F5),
    devicePanelCardBackground: Color(0xFFFFFFFF),
    deviceConnectButtonBackground: Color(0xFF3C3B3F),
    sliderActiveTrackColor: Color(0xFF6A53A7),
    sliderInactiveTrackColor: Color(0xFFF3F4F6),
    presetRowTextColor: Color(0xFF333333),
    secondaryTextColor: Color(0xFF797979),
    repeatModeSelectedIconColor: Color(0xFFFFFFFF),
    repeatModeUnselectedIconColor: Color(0xFF797979),
    switchOpenAsset: 'assets/figma/icons/icon_open.png',
    switchCloseAsset: 'assets/figma/icons/icon_close.png',
    listItemTitleUnselectedColor: Color(0xFF1C1B1F),
    listItemSubtitleUnselectedColor: Color(0xFF79747E),
    timerWheelUnselectedTextColor: Color(0xFFBDBDBD),
    sheetCancelButtonBackground: Color(0xFFD9D9DA),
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
    sheetTopPrimaryText: Color(0xEB3C3A3F),
    sheetActionIconColor: Color(0xEBFFFFFF),
    secondarySheetBackground: Color(0xFF242428),
    devicePanelCardBackground: Color(0xEB2E2E33),
    deviceConnectButtonBackground: Color(0xFF3C3B3F),
    sliderActiveTrackColor: Color(0xFF8B74D1),
    sliderInactiveTrackColor: Color(0x1AFFFFFF),
    presetRowTextColor: Color(0xEBFFFFFF),
    secondaryTextColor: Color(0x94FFFFFF),
    repeatModeSelectedIconColor: Color(0xFF2E2E33),
    repeatModeUnselectedIconColor: Color(0x94FFFFFF),
    switchOpenAsset: 'assets/figma/icons/icon_open_dark.png',
    switchCloseAsset: 'assets/figma/icons/icon_close_dark.png',
    listItemTitleUnselectedColor: Color(0xFFE8DFF9),
    // listItemSubtitleUnselectedColor: Color(0xFFE8DFF9),
    listItemSubtitleUnselectedColor: Color(0xFF8F76BF),
    timerWheelUnselectedTextColor: Color(0x94FFFFFF),
    sheetCancelButtonBackground: Color(0xFF3A3A3F),
  );
}
