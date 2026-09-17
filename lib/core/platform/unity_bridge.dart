import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../logging/app_logger.dart';
import 'unity_message.dart';

part 'unity_bridge.g.dart';

/// Handles JSON message communication with Unity.
class UnityBridge {
  static const _channel = MethodChannel('com.omao/unity');

  final _messageController = StreamController<UnityMessage>.broadcast();

  Stream<UnityMessage> get messages => _messageController.stream;

  UnityBridge() {
    _channel.setMethodCallHandler(_handleUnityMessage);
  }

  Future<void> sendToUnity(UnityMessage message) async {
    AppLogger().info(
      '[UnityBridge] send type=${message.type} '
      'dataKeys=${message.data.keys.join(',')} jsonLen=${jsonEncode(message.toJson()).length}',
    );
    if (message.type == FlutterToUnityMessages.bluetoothState ||
        message.type == FlutterToUnityMessages.bluetoothToggle) {
      AppLogger().info(
        '[BT-Sync] UnityBridge.send type=${message.type} '
        'data=${message.data} ts=${DateTime.now().toIso8601String()}',
      );
    }
    try {
      await _channel.invokeMethod('sendToUnity', message.toJson());
    } catch (error, stackTrace) {
      // Unity may already be leaving, or the host Activity may not have
      // attached its channel yet. Outbound bridge messages are best-effort:
      // a failed send must not strand callers or terminate inbound listeners.
      AppLogger().error(
        '[UnityBridge] sendToUnity FAILED type=${message.type}',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<dynamic> _handleUnityMessage(MethodCall call) async {
    if (call.method == 'onUnityMessage') {
      try {
        final raw = call.arguments;
        if (raw is String && raw.contains('bluetoothSignal')) {
          AppLogger().info(
            '[BT-Sync] UnityBridge.onUnityMessage raw contains bluetoothSignal '
            'len=${raw.length} ts=${DateTime.now().toIso8601String()}',
          );
        }
        AppLogger().info(
          '[UnityBridge] onUnityMessage raw=${raw.runtimeType} '
          'len=${raw is String ? raw.length : -1}',
        );
        final json = jsonDecode(raw as String) as Map<String, dynamic>;
        final message = UnityMessage.fromJson(json);
        AppLogger().info(
          '[UnityBridge] receive type=${message.type} '
          'dataKeys=${message.data.keys.join(',')}',
        );
        if (message.type == UnityToFlutterMessages.bluetoothSignal ||
            message.type == UnityToFlutterMessages.bluetoothSignalEnded ||
            message.type == UnityToFlutterMessages.bluetoothToggle) {
          AppLogger().info(
            '[BT-Sync] UnityBridge.receive type=${message.type} '
            'data=${message.data} ts=${DateTime.now().toIso8601String()}',
          );
        }
        _messageController.add(message);
      } catch (error, stackTrace) {
        AppLogger().error(
          '[UnityBridge] onUnityMessage FAILED',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    return null;
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    _messageController.close();
  }
}

@Riverpod(keepAlive: true)
UnityBridge unityBridge(Ref ref) {
  final bridge = UnityBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
}
