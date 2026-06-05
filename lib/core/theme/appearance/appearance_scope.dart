import 'package:flutter/material.dart';

import 'app_appearance_mode.dart';
import 'app_feature.dart';
import 'appearance_tokens.dart';

/// 在已适配页面根部注入当前模式与模块 Token。
/// 子 Widget 通过 [AppearanceScope.of] / [AppearanceContext] 读取，避免层层传参。
class AppearanceScope extends InheritedWidget {
  const AppearanceScope({
    required this.mode,
    required this.feature,
    required this.controllerTokens,
    required super.child,
    super.key,
  });

  final AppAppearanceMode mode;
  final AppFeature feature;
  final ControllerAppearanceTokens controllerTokens;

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
        controllerTokens != oldWidget.controllerTokens;
  }
}

/// BuildContext 便捷扩展：在 AppearanceScope 内读取 Token。
extension AppearanceContext on BuildContext {
  AppAppearanceMode get appearanceMode =>
      AppearanceScope.of(this).mode;

  ControllerAppearanceTokens get controllerAppearanceTokens =>
      AppearanceScope.of(this).controllerTokens;
}
