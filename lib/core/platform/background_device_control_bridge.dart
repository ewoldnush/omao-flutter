import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Flutter 与 Android 悬浮窗设备控制的 MethodChannel 桥接。
class BackgroundDeviceControlBridge {
  static const _channel = MethodChannel('com.omao/background_control');

  final _actionController =
      StreamController<BackgroundControlNativeAction>.broadcast();

  Stream<BackgroundControlNativeAction> get actionStream =>
      _actionController.stream;

  BackgroundDeviceControlBridge() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  Future<T?> _tryInvoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (_) {
      return null;
    } on MissingPluginException catch (_) {
      return null;
    }
  }

  Future<bool> isOverlayPermissionGranted() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    final result = await _tryInvoke<bool>('isOverlayPermissionGranted');
    return result ?? false;
  }

  Future<void> openOverlayPermissionSettings() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _tryInvoke<void>('openOverlayPermissionSettings');
  }

  Future<bool> showFloatingWindow({required int sessionGeneration}) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    final shown = await _tryInvoke<bool>('showFloatingWindow', {
      'sessionGeneration': sessionGeneration,
    });
    return shown ?? false;
  }

  Future<void> hideFloatingWindow() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _tryInvoke<void>('hideFloatingWindow');
  }

  /// Revokes [sessionGeneration] in the native host before local cleanup.
  /// Delayed commands from this or any earlier generation are then rejected
  /// even if Flutter later activates a newer account session.
  Future<void> invalidateSession(int sessionGeneration) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _tryInvoke<void>('invalidateSession', {
      'sessionGeneration': sessionGeneration,
    });
  }

  /// 模拟 Home 键，将 App 退到后台。
  Future<void> moveAppToBackground({required int sessionGeneration}) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _tryInvoke<void>('moveAppToBackground', {
      'sessionGeneration': sessionGeneration,
    });
  }

  Future<void> syncFloatingUi({
    required int sessionGeneration,
    required String swingStatus,
    required String vibrationStatus,
    required bool isConnected,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _tryInvoke<void>('syncFloatingUi', {
      'sessionGeneration': sessionGeneration,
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
        final sessionGeneration = map['sessionGeneration'];
        if (channel == null || intensity is! int) {
          return;
        }
        _actionController.add(
          BackgroundControlNativeAction.channelLevel(
            channel: channel,
            intensity: intensity,
            sessionGeneration:
                sessionGeneration is int ? sessionGeneration : null,
          ),
        );
      case 'onOpenAppFromFloating':
        final args = call.arguments;
        final generation =
            args is Map
                ? Map<String, dynamic>.from(args)['sessionGeneration']
                : null;
        _actionController.add(
          BackgroundControlNativeAction.openApp(
            sessionGeneration: generation is int ? generation : null,
          ),
        );
      case 'onOverlayPermissionGranted':
        _actionController.add(
          const BackgroundControlNativeAction.overlayPermissionGranted(),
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
  overlayPermissionGranted,
}

class BackgroundControlNativeAction {
  const BackgroundControlNativeAction.channelLevel({
    required this.channel,
    required this.intensity,
    required this.sessionGeneration,
  }) : type = BackgroundControlActionType.channelLevel;

  const BackgroundControlNativeAction.openApp({this.sessionGeneration})
    : type = BackgroundControlActionType.openApp,
      channel = null,
      intensity = null;

  const BackgroundControlNativeAction.overlayPermissionGranted()
    : type = BackgroundControlActionType.overlayPermissionGranted,
      channel = null,
      intensity = null,
      sessionGeneration = null;

  final BackgroundControlActionType type;
  final String? channel;
  final int? intensity;
  final int? sessionGeneration;
}
