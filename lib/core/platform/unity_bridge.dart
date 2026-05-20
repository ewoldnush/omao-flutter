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
    await _channel.invokeMethod('sendToUnity', message.toJson());
  }

  Future<dynamic> _handleUnityMessage(MethodCall call) async {
    if (call.method == 'onUnityMessage') {
      try {
        final raw = call.arguments;
        AppLogger().info(
          '[UnityBridge] onUnityMessage raw=${raw.runtimeType} '
          'len=${raw is String ? raw.length : -1}',
        );
        final json =
            jsonDecode(raw as String) as Map<String, dynamic>;
        final message = UnityMessage.fromJson(json);
        AppLogger().info(
          '[UnityBridge] receive type=${message.type} '
          'dataKeys=${message.data.keys.join(',')}',
        );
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
    _messageController.close();
  }
}

@Riverpod(keepAlive: true)
UnityBridge unityBridge(Ref ref) {
  final bridge = UnityBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
}
