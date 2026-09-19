import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/playlist.dart';

/// 播放设置本地持久化:播放模式 + 上次定时关闭时长。
/// 播放模式默认 sequential;上次定时默认 15 分钟。
class PlaySettingsStorage {
  // SharedPreferences 键名
  static const _repeatModeKey = 'play_settings.repeat_mode';
  static const _lastSleepDurationKey =
      'play_settings.last_sleep_duration_seconds';

  /// 默认 15 分钟 — 既作为弹框头部"上次定时"的默认展示,
  /// 也作为首次打开开关、无任何持久化值时启动倒计时的初始时长。
  static const int defaultSleepDurationSeconds = 15 * 60;

  /// 首次进入默认播放模式。
  static const RepeatMode defaultRepeatMode = RepeatMode.sequential;

  /// 读取上次保存的播放模式;无值或非法值时回落到默认。
  Future<RepeatMode> getRepeatMode() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_repeatModeKey);
    if (raw == null || raw.isEmpty) return defaultRepeatMode;
    for (final mode in RepeatMode.values) {
      if (mode.name == raw) return mode;
    }
    return defaultRepeatMode;
  }

  /// 写入当前播放模式(枚举名字符串)。
  Future<void> setRepeatMode(RepeatMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_repeatModeKey, mode.name);
  }

  /// 读取上次保存的定时关闭时长(秒);无值或非法值回落到默认 15 分钟。
  Future<int> getLastSleepDurationSeconds() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getInt(_lastSleepDurationKey);
    if (value == null || value <= 0) return defaultSleepDurationSeconds;
    return value;
  }

  /// 写入当前定时时长(秒);非正值丢弃。
  Future<void> setLastSleepDurationSeconds(int seconds) async {
    if (seconds <= 0) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastSleepDurationKey, seconds);
  }
}
