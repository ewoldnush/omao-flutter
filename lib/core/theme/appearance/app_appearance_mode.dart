/// 应用外观模式枚举。
/// 前期仅 light / dark；后续可扩展 gray、system 等。
enum AppAppearanceMode {
  light,
  dark,
}

extension AppAppearanceModeX on AppAppearanceMode {
  bool get isDark => this == AppAppearanceMode.dark;

  /// SharedPreferences 持久化字符串。
  String get storageValue => name;

  static AppAppearanceMode fromStorage(String? raw) {
    if (raw == AppAppearanceMode.dark.name) {
      return AppAppearanceMode.dark;
    }
    return AppAppearanceMode.light;
  }
}
