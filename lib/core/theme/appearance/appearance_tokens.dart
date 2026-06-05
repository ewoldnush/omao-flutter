import 'package:flutter/material.dart';

import 'app_appearance_mode.dart';
import 'app_feature.dart';

/// Controller 模块语义色 Token（示例：Scaffold 背景）。
/// 亮色值与 [ControllerAssets.background] 一致；暗色见 [ControllerAppearanceTokens.dark]。
@immutable
class ControllerAppearanceTokens {
  const ControllerAppearanceTokens({
    required this.scaffoldBackground,
    required this.pageBackgroundBase,
    required this.pageBackgroundGradientTop,
    required this.pageBackgroundGradientBottom,
    required this.deviceConnectItemBackground,
    required this.deviceConnectItemTitle,
    required this.deviceConnectItemConnectButtonBackground,
    required this.settingCardBackgroundAsset,
    required this.deviceStatusCardBackgroundAsset,
    required this.waveformEditorGradientTop,
    required this.waveformEditorGradientBottom,
  });

  final Color scaffoldBackground;

  /// [_buildBackground] 底层纯色（ColoredBox）。
  final Color pageBackgroundBase;

  /// [_buildBackground] 顶部渐变区上/下色（与亮色同为 ~70% 透明度写法 0xB3）。
  final Color pageBackgroundGradientTop;
  final Color pageBackgroundGradientBottom;

  /// [ControllerDeviceConnectItem] 卡片背景。
  final Color deviceConnectItemBackground;

  /// [ControllerDeviceConnectItem] 设备名称文字色。
  final Color deviceConnectItemTitle;

  /// [ControllerDeviceConnectItem] 「连接」按钮背景。
  final Color deviceConnectItemConnectButtonBackground;

  /// [ControllerSettingCard] 卡片背景图。
  final String settingCardBackgroundAsset;

  /// [ControllerDeviceStatusCard] 卡片背景图。
  final String deviceStatusCardBackgroundAsset;

  /// [EditWaveformsMainScreen] / [NewWaveformScreen] 页面渐变上/下色。
  final Color waveformEditorGradientTop;
  final Color waveformEditorGradientBottom;

  /// 亮色：#EAEAEA 底 + #634E83 → #EAEAEA 渐变。
  static const light = ControllerAppearanceTokens(
    scaffoldBackground: Color(0xFFEAEAEA),
    pageBackgroundBase: Color(0xFFEAEAEA),
    pageBackgroundGradientTop: Color(0xB3634E83),
    pageBackgroundGradientBottom: Color(0xB3EAEAEA),
    deviceConnectItemBackground: Color(0xFFFFFFFF),
    deviceConnectItemTitle: Color(0xFF434343),
    deviceConnectItemConnectButtonBackground: Color(0xFFF3EFFD),
    settingCardBackgroundAsset:
        'assets/figma/controller/icon_control_setting_bg.png',
    deviceStatusCardBackgroundAsset:
        'assets/figma/controller/icon_control_status_bg.png',
    waveformEditorGradientTop: Color(0xFF8C7ABF),
    waveformEditorGradientBottom: Color.fromRGBO(250, 250, 250, 0.98),
  );

  /// 暗色：#181818 底 + #48375A → #181818 渐变。
  static const dark = ControllerAppearanceTokens(
    scaffoldBackground: Color(0xFF181818),
    pageBackgroundBase: Color(0xFF181818),
    pageBackgroundGradientTop: Color(0xB348375A),
    pageBackgroundGradientBottom: Color(0xB3181818),
    deviceConnectItemBackground: Color(0xFF242428),
    deviceConnectItemTitle: Color(0xEBFFFFFF),
    deviceConnectItemConnectButtonBackground: Color(0x2EB7A9E5),
    settingCardBackgroundAsset:
        'assets/figma/controller/icon_control_setting_bg_dark.png',
    deviceStatusCardBackgroundAsset:
        'assets/figma/controller/icon_control_status_bg_dark.png',
    waveformEditorGradientTop: Color(0xFF2C2342),
    waveformEditorGradientBottom: Color(0xFF8C7ABF),
  );
}

/// 按模式 / 模块解析 Token 的工厂（后续 Player 等同理扩展）。
abstract final class AppearanceTokenCatalog {
  static ControllerAppearanceTokens controller(AppAppearanceMode mode) {
    return switch (mode) {
      AppAppearanceMode.light => ControllerAppearanceTokens.light,
      AppAppearanceMode.dark => ControllerAppearanceTokens.dark,
    };
  }

  /// 统一入口，便于 Scope 按 feature 注入。
  static ControllerAppearanceTokens forFeature(
    AppFeature feature,
    AppAppearanceMode mode,
  ) {
    return switch (feature) {
      AppFeature.controller => controller(mode),
      // Player 暗色 Token 后续在此补充。
      AppFeature.player => controller(mode),
    };
  }
}
