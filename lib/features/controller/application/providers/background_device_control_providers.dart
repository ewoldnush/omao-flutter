import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/background_device_control_bridge.dart';
import '../../domain/models/background_control_strength.dart';
import 'controller_connection_flow.dart';
import 'controller_providers.dart';

/// 控制页底部悬浮开关状态。仅在 ControllerScreen 存活期间有意义。
class BackgroundDeviceControlUiState {
  const BackgroundDeviceControlUiState({
    this.isSwitchOn = false,
    this.awaitingAccessibilityGrant = false,
  });

  final bool isSwitchOn;
  final bool awaitingAccessibilityGrant;

  BackgroundDeviceControlUiState copyWith({
    bool? isSwitchOn,
    bool? awaitingAccessibilityGrant,
  }) {
    return BackgroundDeviceControlUiState(
      isSwitchOn: isSwitchOn ?? this.isSwitchOn,
      awaitingAccessibilityGrant:
          awaitingAccessibilityGrant ?? this.awaitingAccessibilityGrant,
    );
  }
}

final backgroundDeviceControlBridgeProvider =
    Provider<BackgroundDeviceControlBridge>((ref) {
      final bridge = BackgroundDeviceControlBridge();
      ref.onDispose(bridge.dispose);
      return bridge;
    });

final backgroundDeviceControlProvider = NotifierProvider<
  BackgroundDeviceControlNotifier,
  BackgroundDeviceControlUiState
>(BackgroundDeviceControlNotifier.new);

class BackgroundDeviceControlNotifier
    extends Notifier<BackgroundDeviceControlUiState> {
  static const _tag = 'BackgroundDeviceControlNotifier';

  StreamSubscription<BackgroundControlNativeAction>? _nativeActionSub;
  StreamSubscription<BleConnectionState>? _connectionSub;
  DateTime? _selfBackgroundedAt;
  bool _isActivating = false;

  @override
  BackgroundDeviceControlUiState build() {
    ref.onDispose(_disposeSubscriptions);

    final bridge = ref.read(backgroundDeviceControlBridgeProvider);
    _nativeActionSub ??= bridge.actionStream.listen(_onNativeAction);

    _connectionSub ??= ref
        .read(bleConnectionManagerProvider)
        .connectionStateStream
        .listen((connectionState) {
          if (connectionState == BleConnectionState.disconnected &&
              state.isSwitchOn) {
            unawaited(disableSwitch());
          }
        });

    // 控制页强度变化时同步到大悬浮框，保持两边档位一致。
    ref.listen(controllerStateNotifierProvider, (previous, next) {
      if (!state.isSwitchOn) {
        return;
      }
      unawaited(_syncFloatingUi());
    });

    ref.listen(controllerConnectionFlowProvider, (previous, next) {
      if (!state.isSwitchOn) {
        return;
      }
      unawaited(_syncFloatingUi());
    });

    return const BackgroundDeviceControlUiState();
  }

  Future<bool> tryEnableSwitch() async {
    final connectionFlow = ref.read(controllerConnectionFlowProvider);
    if (!connectionFlow.isConnected) {
      return false;
    }

    if (!Platform.isAndroid) {
      return false;
    }

    final bridge = ref.read(backgroundDeviceControlBridgeProvider);
    final enabled = await bridge.isAccessibilityEnabled();
    if (!enabled) {
      state = state.copyWith(awaitingAccessibilityGrant: true);
      return false;
    }

    await _activate();
    return true;
  }

  Future<void> onAccessibilityGranted() async {
    if (!state.awaitingAccessibilityGrant || state.isSwitchOn) {
      return;
    }
    await _activate();
  }

  /// 从系统设置返回后重试检测无障碍权限（部分机型 Settings 更新有延迟）。
  Future<bool> retryActivateAfterAccessibilityGrant() async {
    if (!state.awaitingAccessibilityGrant || state.isSwitchOn) {
      return false;
    }

    final bridge = ref.read(backgroundDeviceControlBridgeProvider);
    const retryDelays = [
      Duration.zero,
      Duration(milliseconds: 300),
      Duration(milliseconds: 800),
    ];

    for (final delay in retryDelays) {
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      final enabled = await bridge.isAccessibilityEnabled();
      if (enabled) {
        await onAccessibilityGranted();
        return true;
      }
    }
    return false;
  }

  void markAwaitingAccessibility() {
    state = state.copyWith(awaitingAccessibilityGrant: true);
  }

  /// 从桌面图标回到前台：关开关、关悬浮框，设备强度保持不变。
  Future<void> handleForegroundFromAppEntry() async {
    if (!state.isSwitchOn || _isActivating) {
      return;
    }
    final selfBackgroundedAt = _selfBackgroundedAt;
    if (selfBackgroundedAt != null &&
        DateTime.now().difference(selfBackgroundedAt) <
            const Duration(milliseconds: 800)) {
      return;
    }
    _selfBackgroundedAt = null;
    await disableSwitch();
  }

  /// 关闭底部开关并隐藏悬浮框；不复位控制页强度，设备继续按当前档位输出。
  Future<void> disableSwitch() async {
    if (!state.isSwitchOn && !state.awaitingAccessibilityGrant) {
      await ref.read(backgroundDeviceControlBridgeProvider).hideFloatingWindow();
      return;
    }
    state = state.copyWith(
      isSwitchOn: false,
      awaitingAccessibilityGrant: false,
    );
    await ref.read(backgroundDeviceControlBridgeProvider).hideFloatingWindow();
    AppLogger().info('$_tag: switch disabled, device intensity kept');
  }

  Future<void> _activate() async {
    _isActivating = true;
    _selfBackgroundedAt = DateTime.now();
    try {
      state = state.copyWith(
        isSwitchOn: true,
        awaitingAccessibilityGrant: false,
      );
      final bridge = ref.read(backgroundDeviceControlBridgeProvider);
      await bridge.showFloatingWindow();
      await _syncFloatingUi();
      await bridge.moveAppToBackground();
      _selfBackgroundedAt = DateTime.now();
    } finally {
      _isActivating = false;
    }
    AppLogger().info('$_tag: switch enabled, floating window shown');
  }

  Future<void> _syncFloatingUi() async {
    final controller = ref.read(controllerStateNotifierProvider);
    final connected = ref.read(controllerConnectionFlowProvider).isConnected;
    final swing = BackgroundStrengthLevelX.fromIntensity(
      controller.swingIntensity,
    );
    final vibration = BackgroundStrengthLevelX.fromIntensity(
      controller.vibrationIntensity,
    );
    await ref
        .read(backgroundDeviceControlBridgeProvider)
        .syncFloatingUi(
          swingStatus: swing.swingStatusLabel,
          vibrationStatus: vibration.vibrationStatusLabel,
          isConnected: connected,
        );
  }

  Future<void> _onNativeAction(BackgroundControlNativeAction action) async {
    switch (action.type) {
      case BackgroundControlActionType.accessibilityGranted:
        await onAccessibilityGranted();
      case BackgroundControlActionType.openApp:
        await disableSwitch();
      case BackgroundControlActionType.channelLevel:
        final channel = action.channel;
        final intensity = action.intensity;
        if (channel == null || intensity == null) {
          return;
        }
        final notifier = ref.read(controllerStateNotifierProvider.notifier);
        if (channel == 'swing') {
          notifier.setSwingIntensity(intensity);
        } else if (channel == 'vibration') {
          notifier.setVibrationIntensity(intensity);
        }
    }
  }

  void _disposeSubscriptions() {
    unawaited(_nativeActionSub?.cancel());
    unawaited(_connectionSub?.cancel());
    unawaited(
      ref.read(backgroundDeviceControlBridgeProvider).hideFloatingWindow(),
    );
  }
}
