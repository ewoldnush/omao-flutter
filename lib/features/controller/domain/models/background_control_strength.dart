/// 后台悬浮控制强度档位，与 ControllerProductPage 的 0/33/66/100 对齐。
enum BackgroundStrengthLevel {
  off,
  weak,
  medium,
  strong,
}

extension BackgroundStrengthLevelX on BackgroundStrengthLevel {
  /// 映射到控制页强度滑条使用的数值。
  int get intensityValue => switch (this) {
    BackgroundStrengthLevel.off => 0,
    BackgroundStrengthLevel.weak => 33,
    BackgroundStrengthLevel.medium => 66,
    BackgroundStrengthLevel.strong => 100,
  };

  String get swingStatusLabel => switch (this) {
    BackgroundStrengthLevel.off => '摇摆 关',
    BackgroundStrengthLevel.weak => '摇摆 弱',
    BackgroundStrengthLevel.medium => '摇摆 中',
    BackgroundStrengthLevel.strong => '摇摆 强',
  };

  String get vibrationStatusLabel => switch (this) {
    BackgroundStrengthLevel.off => '震动 关',
    BackgroundStrengthLevel.weak => '震动 弱',
    BackgroundStrengthLevel.medium => '震动 中',
    BackgroundStrengthLevel.strong => '震动 强',
  };

  /// 关 → 弱 → 中 → 强 → 关。
  BackgroundStrengthLevel get nextCycled => switch (this) {
    BackgroundStrengthLevel.off => BackgroundStrengthLevel.weak,
    BackgroundStrengthLevel.weak => BackgroundStrengthLevel.medium,
    BackgroundStrengthLevel.medium => BackgroundStrengthLevel.strong,
    BackgroundStrengthLevel.strong => BackgroundStrengthLevel.off,
  };

  static BackgroundStrengthLevel fromIntensity(int value) {
    if (value <= 0) {
      return BackgroundStrengthLevel.off;
    }
    if (value <= 33) {
      return BackgroundStrengthLevel.weak;
    }
    if (value <= 66) {
      return BackgroundStrengthLevel.medium;
    }
    return BackgroundStrengthLevel.strong;
  }
}
