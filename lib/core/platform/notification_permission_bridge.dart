import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NotificationPermissionStatus {
  const NotificationPermissionStatus({
    required this.appNotificationsEnabled,
    required this.notificationPermissionGranted,
    required this.mediaChannelEnabled,
    required this.enabled,
  });

  final bool appNotificationsEnabled;
  final bool notificationPermissionGranted;
  final bool mediaChannelEnabled;
  final bool enabled;

  factory NotificationPermissionStatus.fromMap(Map<Object?, Object?> map) {
    bool readBool(String key) => map[key] == true;

    return NotificationPermissionStatus(
      appNotificationsEnabled: readBool('appNotificationsEnabled'),
      notificationPermissionGranted: readBool('notificationPermissionGranted'),
      mediaChannelEnabled: readBool('mediaChannelEnabled'),
      enabled: readBool('enabled'),
    );
  }
}

class NotificationPermissionBridge {
  static const _channel = MethodChannel('com.omao/notification_permission');
  static bool _handlerInstalled = false;
  static VoidCallback? _onSettingsReturned;

  NotificationPermissionBridge() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNotificationSettingsReturned') {
        _onSettingsReturned?.call();
      }
    });
  }

  void setOnSettingsReturned(VoidCallback? callback) {
    _onSettingsReturned = callback;
  }

  Future<NotificationPermissionStatus> getStatus() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const NotificationPermissionStatus(
        appNotificationsEnabled: true,
        notificationPermissionGranted: true,
        mediaChannelEnabled: true,
        enabled: true,
      );
    }

    try {
      final result = await _channel.invokeMethod<Object?>(
        'getNotificationStatus',
      );
      if (result is Map) {
        return NotificationPermissionStatus.fromMap(
          Map<Object?, Object?>.from(result),
        );
      }
    } on PlatformException catch (_) {
      // 检查失败不应阻断播放。
    } on MissingPluginException catch (_) {
      // 非 Android 或旧安装包没有该接口时继续播放。
    }

    return const NotificationPermissionStatus(
      appNotificationsEnabled: true,
      notificationPermissionGranted: true,
      mediaChannelEnabled: true,
      enabled: true,
    );
  }

  Future<void> openSettings() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('openNotificationSettings');
    } on PlatformException catch (_) {
      // 设置页不可用时静默失败，不影响播放。
    } on MissingPluginException catch (_) {
      // 非 Android 或旧安装包没有该接口时静默失败。
    }
  }
}
