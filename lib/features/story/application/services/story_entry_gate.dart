import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/router/route_names.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../auth/application/services/verification_guard.dart';
import '../../../device/application/providers/device_binding_providers.dart';
import '../../../device/domain/models/device_binding.dart';
import '../../../device/application/providers/device_history_providers.dart';

/// 进剧情前的入场闸门——必须满足：
///   1. 实名认证已通过（VerificationGuard）
///   2. 至少有一次成功设备连接：
///      a) `GET /userDevices/me` 非空 → 跨设备权威，放行
///      b) 后端明确返回空 → 不放行，弹窗引导去连接
///      c) 后端不可达（网络断开/超时）→ 本地 resolved bindings 兜底
///      d) 兜底也没有 → 弹紫白对话框，"去连接"跳控制器，"确定"取消
///
/// 在跳进 `RouteNames.story` 前调用。这样不通过时弹窗直接出现在调用页面
/// （首页 / 介绍页等），不会先把用户带进 story_screen 的黑色加载背景。
class StoryEntryGate {
  StoryEntryGate._();

  /// 返回 true 表示放行，可以 push `RouteNames.story`。
  /// 返回 false 表示已被某一关挡下，调用方什么都不要再做（弹窗 / 跳转
  /// 已由本方法处理完毕）。
  static Future<bool> check(
    BuildContext context,
    WidgetRef ref, {
    bool Function()? isCurrent,
  }) async {
    bool valid() => context.mounted && (isCurrent?.call() ?? true);
    if (!context.mounted || !valid()) return false;
    AppLogger().unityEntry('gate verification start');
    // 第一关：实名认证
    // Unity is a restricted entry point: always use the server's latest
    // verification result instead of the cached login state.
    final verified = await VerificationGuard.check(
      context,
      ref,
      forceRemoteCheck: true,
      isCurrent: isCurrent,
    );
    AppLogger().unityEntry('gate verification complete passed=$verified');
    if (!verified) return false;
    if (!context.mounted || !valid()) return false;

    // 第二关：设备连接历史
    bool? backendHasConnected;
    AppLogger().unityEntry('gate device history start');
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
    AppLogger().unityEntry(
      'gate device history complete result=$backendHasConnected',
    );
    if (!context.mounted || !valid()) return false;
    if (backendHasConnected == null) {
      ref.invalidate(hasEverConnectedDeviceProvider);
    }
    if (!context.mounted || !valid()) return false;
    if (backendHasConnected == true) return true;

    // 后端成功响应但无连接记录 → 不以本地数据放行。
    if (backendHasConnected == false) {
      return _showNoDeviceDialog(context, valid);
    }

    // 网络不可用/超时 → 仅在此情况下用任一已确认的本地 binding 兜底。
    // Story does not choose a control target here; it only verifies that this
    // account has connected a recoverable device before.
    final localBindingsAsync = ref.read(activeDeviceBindingsProvider);
    AppLogger().unityEntry('gate local device history fallback');
    final localBindings = localBindingsAsync.valueOrNull;
    if (localBindings?.any(
          (binding) =>
              binding.identityStatus == DeviceBindingIdentityStatus.resolved,
        ) ==
        true) {
      return true;
    }

    try {
      final fetched = await ref.read(activeDeviceBindingsProvider.future);
      if (!context.mounted || !valid()) return false;
      if (fetched.any(
        (binding) =>
            binding.identityStatus == DeviceBindingIdentityStatus.resolved,
      )) {
        return true;
      }
    } catch (error) {
      AppLogger().warning(
        '[StoryEntryGate] deviceBindings read failed: $error',
      );
    }
    if (!context.mounted || !valid()) return false;

    return _showNoDeviceDialog(context, valid);
  }

  static Future<bool> _showNoDeviceDialog(
    BuildContext context,
    bool Function() valid,
  ) async {
    final goConnect = await showOmaoConfirmDialog(
      context,
      title: '未连接设备',
      message: '未连接过设备无法进入剧情',
      cancelLabel: '确定',
      confirmLabel: '去连接',
      messageAlign: TextAlign.center,
    );
    if (!context.mounted || !valid()) return false;
    if (goConnect == true) {
      context.goNamed(RouteNames.controller);
    }
    return false;
  }
}
