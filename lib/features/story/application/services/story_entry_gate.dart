import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/router/route_names.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../auth/application/services/verification_guard.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../device/application/providers/device_history_providers.dart';

/// 进剧情前的入场闸门——必须满足：
///   1. 实名认证已通过（VerificationGuard）
///   2. 至少有一次成功设备连接：
///      a) `GET /userDevices/me` 非空 → 跨设备权威，放行
///      b) 后端为空 → 看本地 active_binding 兜底
///      c) 后端不可达 → 同样退到 active_binding
///      d) 都没有 → 弹紫白对话框，"去连接"跳控制器，"确定"取消
///
/// 在跳进 `RouteNames.story` 前调用。这样不通过时弹窗直接出现在调用页面
/// （首页 / 介绍页等），不会先把用户带进 story_screen 的黑色加载背景。
class StoryEntryGate {
  StoryEntryGate._();

  /// 返回 true 表示放行，可以 push `RouteNames.story`。
  /// 返回 false 表示已被某一关挡下，调用方什么都不要再做（弹窗 / 跳转
  /// 已由本方法处理完毕）。
  static Future<bool> check(BuildContext context, WidgetRef ref) async {
    // 第一关：实名认证
    final verified = await VerificationGuard.check(context, ref);
    if (!verified) return false;
    if (!context.mounted) return false;

    // 第二关：设备连接历史
    bool? backendHasConnected;
    try {
      // keepAlive provider 可能缓存了旧的"未连接过"，先 invalidate 再读。
      ref.invalidate(hasEverConnectedDeviceProvider);
      backendHasConnected = await ref.read(
        hasEverConnectedDeviceProvider.future,
      );
    } catch (error, stackTrace) {
      AppLogger().warning('[StoryEntryGate] /userDevices/me failed: $error');
      AppLogger().debug('[StoryEntryGate] stack: $stackTrace');
      backendHasConnected = null;
    }
    if (backendHasConnected == null) {
      ref.invalidate(hasEverConnectedDeviceProvider);
    }
    if (!context.mounted) return false;
    if (backendHasConnected == true) return true;

    // 后端说"无"或拿不到 → 用本地 active device binding 兜底。
    final localBindingAsync = ref.read(activeDeviceBindingProvider);
    final localBinding = localBindingAsync.valueOrNull;
    if (localBinding != null) return true;

    try {
      final fetched = await ref.read(activeDeviceBindingProvider.future);
      if (!context.mounted) return false;
      if (fetched != null) return true;
    } catch (error) {
      AppLogger().warning(
        '[StoryEntryGate] activeDeviceBinding read failed: $error',
      );
    }
    if (!context.mounted) return false;

    // 都没有 → 弹紫白对话框
    final goConnect = await showOmaoConfirmDialog(
      context,
      title: '未连接设备',
      message: '未连接过设备无法进入剧情',
      cancelLabel: '确定',
      confirmLabel: '去连接',
      messageAlign: TextAlign.center,
    );
    if (!context.mounted) return false;
    if (goConnect == true) {
      // 从首页直接跳设备页（不需要 pop，调用方还没 push 过 story_screen）。
      context.goNamed(RouteNames.controller);
    }
    return false;
  }
}
