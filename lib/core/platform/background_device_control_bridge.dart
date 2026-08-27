import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Flutter 与 Android 无障碍悬浮框的 MethodChannel 桥接。
class BackgroundDeviceControlBridge {
  static const _channel = MethodChannel('com.omao/background_control');

  final _actionController =
      StreamController<BackgroundControlNativeAction>.broadcast();

  Stream<BackgroundControlNativeAction> get actionStream =>
      _actionController.stream;

  BackgroundDeviceControlBridge() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  Future<bool> isAccessibilityEnabled() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    final result = await _channel.invokeMethod<bool>('isAccessibilityEnabled');
    return result ?? false;
  }

  Future<void> openAccessibilitySettings() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _channel.invokeMethod<void>('openAccessibilitySettings');
  }

  Future<void> showFloatingWindow() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _channel.invokeMethod<void>('showFloatingWindow');
  }

  Future<void> hideFloatingWindow() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _channel.invokeMethod<void>('hideFloatingWindow');
  }

  /// 模拟 Home 键，将 App 退到后台。
  Future<void> moveAppToBackground() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _channel.invokeMethod<void>('moveAppToBackground');
  }

  Future<void> syncFloatingUi({
    required String swingStatus,
    required String vibrationStatus,
    required bool isConnected,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _channel.invokeMethod<void>('syncFloatingUi', {
      'swingStatus': swingStatus,
      'vibrationStatus': vibrationStatus,
      'isConnected': isConnected,
    });
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onChannelLevelChanged':
        final args = call.arguments;
        if (args is! Map) {
          return;
        }
        final map = Map<String, dynamic>.from(args);
        final channel = map['channel'] as String?;
        final intensity = map['intensity'];
        if (channel == null || intensity is! int) {
          return;
        }
        _actionController.add(
          BackgroundControlNativeAction.channelLevel(
            channel: channel,
            intensity: intensity,
          ),
        );
      case 'onOpenAppFromFloating':
        _actionController.add(const BackgroundControlNativeAction.openApp());
      case 'onAccessibilityGranted':
        _actionController.add(
          const BackgroundControlNativeAction.accessibilityGranted(),
        );
    }
  }

  void dispose() {
    _actionController.close();
    _channel.setMethodCallHandler(null);
  }
}

enum BackgroundControlActionType {
  channelLevel,
  openApp,
  accessibilityGranted,
}

class BackgroundControlNativeAction {
  const BackgroundControlNativeAction.channelLevel({
    required this.channel,
    required this.intensity,
  }) : type = BackgroundControlActionType.channelLevel;

  const BackgroundControlNativeAction.openApp()
    : type = BackgroundControlActionType.openApp,
      channel = null,
      intensity = null;

  const BackgroundControlNativeAction.accessibilityGranted()
    : type = BackgroundControlActionType.accessibilityGranted,
      channel = null,
      intensity = null;

  final BackgroundControlActionType type;
  final String? channel;
  final int? intensity;
}
