import 'app_appearance_mode.dart';
import 'app_feature.dart';
import 'controller_appearance_tokens.dart';
import 'player_appearance_tokens.dart';

/// 按模式 / 模块解析 Token 的工厂。
abstract final class AppearanceTokenCatalog {
  static ControllerAppearanceTokens controller(AppAppearanceMode mode) {
    return switch (mode) {
      AppAppearanceMode.light => ControllerAppearanceTokens.light,
      AppAppearanceMode.dark => ControllerAppearanceTokens.dark,
    };
  }

  static PlayerAppearanceTokens player(AppAppearanceMode mode) {
    return switch (mode) {
      AppAppearanceMode.light => PlayerAppearanceTokens.light,
      AppAppearanceMode.dark => PlayerAppearanceTokens.dark,
    };
  }

  /// 统一入口，便于 Scope 按 feature 注入。
  static ControllerAppearanceTokens forFeature(
    AppFeature feature,
    AppAppearanceMode mode,
  ) {
    return switch (feature) {
      AppFeature.controller => controller(mode),
      AppFeature.player => controller(mode),
    };
  }
}
