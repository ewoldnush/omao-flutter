import 'package:shared_preferences/shared_preferences.dart';

import 'app_appearance_mode.dart';

/// 外观模式本地持久化（SharedPreferences）。
class AppAppearanceStorage {
  static const _storageKey = 'app.appearance_mode';

  /// 读取上次保存的模式；无值或非法值默认 light。
  Future<AppAppearanceMode> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppAppearanceModeX.fromStorage(prefs.getString(_storageKey));
  }

  Future<void> save(AppAppearanceMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, mode.storageValue);
  }
}
