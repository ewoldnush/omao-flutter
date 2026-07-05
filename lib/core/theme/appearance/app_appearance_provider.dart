import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'app_appearance_mode.dart';
import 'app_appearance_storage.dart';

part 'app_appearance_provider.g.dart';

/// 提供 [AppAppearanceStorage] 实例。
@riverpod
AppAppearanceStorage appAppearanceStorage(Ref ref) {
  return AppAppearanceStorage();
}

/// 全局外观模式状态源（keepAlive：跨 Tab / 路由保持）。
@Riverpod(keepAlive: true)
class AppAppearance extends _$AppAppearance {
  @override
  AppAppearanceMode build() {
    // 启动后异步 hydrate，避免阻塞首帧。
    Future.microtask(_hydrateFromStorage);
    return AppAppearanceMode.light;
  }

  Future<void> _hydrateFromStorage() async {
    final stored = await ref.read(appAppearanceStorageProvider).load();
    if (stored != state) {
      state = stored;
    }
  }

  /// 切换模式并写入本地；返回切换后的模式供 UI 弹框使用。
  Future<AppAppearanceMode> setMode(AppAppearanceMode mode) async {
    if (state == mode) return mode;
    await ref.read(appAppearanceStorageProvider).save(mode);
    state = mode;
    return mode;
  }

  Future<AppAppearanceMode> toggle() {
    final next =
        state.isDark ? AppAppearanceMode.light : AppAppearanceMode.dark;
    return setMode(next);
  }
}
