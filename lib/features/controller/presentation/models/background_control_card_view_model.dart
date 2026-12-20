import 'package:flutter/foundation.dart';

import '../../application/models/background_control_models.dart';

enum BackgroundControlCardViewState {
  off,
  on,
  awaitingPermission,
  activating,
  closing,
  unavailable,
}

@immutable
class BackgroundControlCardViewModel {
  BackgroundControlCardViewModel({
    required this.cardId,
    required this.viewState,
    required this.statusText,
  }) {
    if (cardId.trim().isEmpty || statusText.trim().isEmpty) {
      throw ArgumentError('Card identity and status must not be empty');
    }
  }
  final String cardId;
  final BackgroundControlCardViewState viewState;
  final String statusText;

  factory BackgroundControlCardViewModel.fromState({
    required String cardId,
    required bool isConnected,
    required BackgroundControlPhase phase,
    required BackgroundControlProduct? product,
  }) {
    BackgroundControlCardViewModel value(
      BackgroundControlCardViewState state,
      String text,
    ) => BackgroundControlCardViewModel(
      cardId: cardId,
      viewState: state,
      statusText: text,
    );

    if (phase == BackgroundControlPhase.cleanupFailed) {
      return value(BackgroundControlCardViewState.unavailable, '悬浮窗清理失败');
    }
    if (!isConnected) {
      return value(BackgroundControlCardViewState.unavailable, '当前产品未连接');
    }
    switch (phase) {
      case BackgroundControlPhase.awaitingPermissionConfirmation:
        return value(
          BackgroundControlCardViewState.awaitingPermission,
          '等待确认悬浮窗权限',
        );
      case BackgroundControlPhase.awaitingSystemPermission:
        return value(
          BackgroundControlCardViewState.awaitingPermission,
          '等待系统悬浮窗授权',
        );
      case BackgroundControlPhase.activating:
        return value(BackgroundControlCardViewState.activating, '正在开启悬浮控制');
      case BackgroundControlPhase.closing:
        return value(BackgroundControlCardViewState.closing, '正在关闭悬浮控制');
      case BackgroundControlPhase.on:
        return value(BackgroundControlCardViewState.on, '悬浮控制已开启');
      case BackgroundControlPhase.off:
        if (product?.canControl != true) {
          final reason = switch (product?.disabledReason) {
            BackgroundControlDisabledReason.connectionNotReady => '设备连接尚未就绪',
            BackgroundControlDisabledReason.contextLoading => '正在获取设备能力',
            BackgroundControlDisabledReason.contextFailed => '设备能力暂不可用',
            BackgroundControlDisabledReason.outputStopping => '设备正在停止',
            BackgroundControlDisabledReason.targetUnavailable => '设备暂不可控制',
            BackgroundControlDisabledReason.productConflict => '该型号存在多个连接设备',
            BackgroundControlDisabledReason.controlStateNotAligned =>
              '设备控制状态正在同步',
            null => '正在获取设备状态',
          };
          return value(BackgroundControlCardViewState.unavailable, reason);
        }
        return value(BackgroundControlCardViewState.off, '允许在其他应用上层控制设备');
      case BackgroundControlPhase.cleanupFailed:
        throw StateError('Cleanup failure was already handled');
    }
  }
  bool get isSwitchOn => viewState == BackgroundControlCardViewState.on;
  bool get isBusy =>
      viewState == BackgroundControlCardViewState.activating ||
      viewState == BackgroundControlCardViewState.closing;
  bool get canToggle =>
      viewState == BackgroundControlCardViewState.off ||
      viewState == BackgroundControlCardViewState.on;
}
