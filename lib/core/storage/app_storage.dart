import 'dart:ffi';

import 'package:shared_preferences/shared_preferences.dart';

class AppStorage {
  static const _darkKey = 'is_dark_open';
  static const _firstDarkKey = 'first_dark_open';

  // 1. 定义静态缓存变量，默认 false
  static bool _isDarkOpenCache = false;

  // 2. 提供全局同步调用的 Getter
  static bool get isDarkOpen => _isDarkOpenCache;

  // 3. 预热方法：建议在 App 启动时 main.dart 中调用
  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _isDarkOpenCache = prefs.getBool(_darkKey) ?? false;
  }

  // 4. 保存状态：写入本地的同时更新内存缓存
  static Future<void> saveDark(bool dark) async {
    _isDarkOpenCache = dark; // 立即更新缓存
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_darkKey, dark);
  }

  // 5. 异步获取（保留此方法以备不时之需，但平时可以直接用 isDarkOpen）
  static Future<bool> getDark() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getBool(_darkKey) ?? false;
    _isDarkOpenCache = value;
    return value;
  }

  // 4. 保存状态：写入本地的同时更新内存缓存
  static Future<void> saveFirstDark(bool dark) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_firstDarkKey, dark);
  }

  // 5. 异步获取（保留此方法以备不时之需，但平时可以直接用 isDarkOpen）
  static Future<bool> getFirstDark() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getBool(_firstDarkKey) ?? false;
    return value;
  }
}
