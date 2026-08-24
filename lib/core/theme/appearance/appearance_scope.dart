import 'package:flutter/material.dart';

import 'app_appearance_mode.dart';
import 'app_feature.dart';
import 'controller_appearance_tokens.dart';
import 'player_appearance_tokens.dart';

/// 在已适配页面根部注入当前模式与模块 Token。
/// 各业务页仅注入本模块 Token，例如 [AppearanceScope.controller] / [AppearanceScope.player]。
class AppearanceScope extends InheritedWidget {
  const AppearanceScope._({
    required this.mode,
    required this.feature,
    this.controllerTokens,
    this.playerTokens,
    required super.child,
    super.key,
  });

  /// Controller 模块页面：仅注入 [ControllerAppearanceTokens]。
  factory AppearanceScope.controller({
    required AppAppearanceMode mode,
    required ControllerAppearanceTokens tokens,
    required Widget child,
    Key? key,
  }) {
    return AppearanceScope._(
      key: key,
      mode: mode,
      feature: AppFeature.controller,
      controllerTokens: tokens,
      child: child,
    );
  }

  /// Player 模块页面：仅注入 [PlayerAppearanceTokens]。
  factory AppearanceScope.player({
    required AppAppearanceMode mode,
    required PlayerAppearanceTokens tokens,
    required Widget child,
    Key? key,
  }) {
    return AppearanceScope._(
      key: key,
      mode: mode,
      feature: AppFeature.player,
      playerTokens: tokens,
      child: child,
    );
  }

  final AppAppearanceMode mode;
  final AppFeature feature;
  final ControllerAppearanceTokens? controllerTokens;
  final PlayerAppearanceTokens? playerTokens;

  static AppearanceScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppearanceScope>();
    assert(scope != null, 'AppearanceScope not found in widget tree');
    return scope!;
  }

  static AppearanceScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AppearanceScope>();
  }

  @override
  bool updateShouldNotify(covariant AppearanceScope oldWidget) {
    return mode != oldWidget.mode ||
        feature != oldWidget.feature ||
        controllerTokens != oldWidget.controllerTokens ||
        playerTokens != oldWidget.playerTokens;
  }
}

/// BuildContext 便捷扩展：在 AppearanceScope 内读取 Token。
extension AppearanceContext on BuildContext {
  AppAppearanceMode get appearanceMode => AppearanceScope.of(this).mode;

  ControllerAppearanceTokens get controllerAppearanceTokens {
    final tokens = AppearanceScope.of(this).controllerTokens;
    assert(
      tokens != null,
      'controllerAppearanceTokens 仅在 AppearanceScope.controller 下可用',
    );
    return tokens!;
  }

  PlayerAppearanceTokens get playerAppearanceTokens {
    final tokens = AppearanceScope.of(this).playerTokens;
    assert(
      tokens != null,
      'playerAppearanceTokens 仅在 AppearanceScope.player 下可用',
    );
    return tokens!;
  }

  /// 无 [AppearanceScope] 时回退亮色 Token，供尚未接入暗色的页面复用 Player 组件。
  PlayerAppearanceTokens get maybePlayerAppearanceTokens =>
      AppearanceScope.maybeOf(this)?.playerTokens ??
      PlayerAppearanceTokens.light;
}
