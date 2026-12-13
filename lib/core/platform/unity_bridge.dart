import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../logging/app_logger.dart';
import 'unity_message.dart';
import 'unity_ingress_message.dart';
import 'unity_host_protocol.dart';

part 'unity_bridge.g.dart';

/// Handles JSON message communication with Unity.
class UnityBridge {
  static const _channel = MethodChannel('com.omao/unity');

  /// A queued receipt means host registration, not Unity consumption.
  Future<UnityHostSubmissionResult> submitUnityState(UnityHostStateEnvelope envelope) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'submitUnityState', envelope.toMap(),
    );
    if (result == null) throw const FormatException('Missing Unity state receipt');
    return UnityHostSubmissionResult.fromMap(result, expected: envelope);
  }

  final _messageController = StreamController<UnityMessage>.broadcast();
  final _storyIngressController = StreamController<UnityIngressMessage>.broadcast();
  final Stopwatch _clock = Stopwatch()..start();
  int Function()? _ingressClock;
  void Function(UnityMessage message, int receivedAtMs)? _ingressReceiver;
  void Function(UnityIngressMessage ingress)? _envelopeReceiver;
  bool Function(UnityIngressMessage ingress)? _ingressConsumer;
  Object? _ingressRegistration;
  void Function(UnityHostEvent event)? _hostEventReceiver;
  Object? _hostEventRegistration;

  void Function() setHostEventReceiver(void Function(UnityHostEvent event) receiver) {
    final registration = Object();
    _hostEventRegistration = registration;
    _hostEventReceiver = receiver;
    return () {
      if (identical(_hostEventRegistration, registration)) {
        _hostEventRegistration = null;
        _hostEventReceiver = null;
      }
    };
  }

  Stream<UnityMessage> get messages => _messageController.stream;
  Stream<UnityIngressMessage> get storyIngress => _storyIngressController.stream;

  UnityBridge() {
    _channel.setMethodCallHandler(_handleUnityMessage);
  }

  /// Installs the synchronous observer before any asynchronous broadcast.
  /// The caller owns the clock and must retain its origin across visits.
  void setIngressReceiver({
    required int Function() clock,
    required void Function(UnityMessage message, int receivedAtMs) receiver,
  }) {
    _ingressRegistration = Object();
    _ingressClock = clock;
    _envelopeReceiver = null;
    _ingressConsumer = null;
    _ingressReceiver = receiver;
  }

  void clearIngressReceiver() {
    _ingressRegistration = null;
    _ingressReceiver = null;
    _envelopeReceiver = null;
    _ingressConsumer = null;
    _ingressClock = null;
  }

  /// Installs a synchronous receiver of the original message and timestamp.
  /// Replaces any previous ingress receiver and its clock as a single pair.
  void Function() setIngressEnvelopeReceiver({
    required int Function() clock,
    required void Function(UnityIngressMessage ingress) receiver,
  }) {
    final registration = Object();
    _ingressRegistration = registration;
    _ingressClock = clock;
    _ingressReceiver = null;
    _ingressConsumer = null;
    _envelopeReceiver = receiver;
    return () {
      if (identical(_ingressRegistration, registration)) {
        clearIngressReceiver();
      }
    };
  }

  /// Routes a message synchronously; returning true consumes it before the
  /// asynchronous message stream. Other messages continue through the stream.
  void Function() setIngressConsumer({
    required int Function() clock,
    required bool Function(UnityIngressMessage ingress) consumer,
  }) {
    final registration = Object();
    _ingressRegistration = registration;
    _ingressClock = clock;
    _ingressReceiver = null;
    _envelopeReceiver = null;
    _ingressConsumer = consumer;
    return () {
      if (identical(_ingressRegistration, registration)) clearIngressReceiver();
    };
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
    if (call.method == 'onUnityHostEvent') {
      final args = call.arguments;
      if (args is Map) {
        try {
          _hostEventReceiver?.call(UnityHostEvent.fromMap(args));
        } on FormatException catch (error, stackTrace) {
          AppLogger().error('[UnityBridge] invalid host event', error: error, stackTrace: stackTrace);
        }
      }
      return null;
    }
    if (call.method == 'onUnityMessage' || call.method == 'onUnityIngress') {
      final receivedAtMs = _ingressClock?.call() ?? _clock.elapsedMilliseconds;
      try {
        final arguments = call.arguments;
        final raw =
            call.method == 'onUnityIngress' && arguments is Map
                ? arguments['json']
                : arguments;
        final evidence =
            call.method == 'onUnityIngress' && arguments is Map
                ? UnityNativeIngressEvidence.fromMap(arguments['evidence'])
                : null;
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
        var consumed = false;
        final consumer = _ingressConsumer;
        if (consumer != null) {
          try {
            consumed = consumer(
              UnityIngressMessage(
                message: message,
                dartReceivedAtMs: receivedAtMs,
                nativeEvidence: evidence,
              ),
            );
          } catch (error, stackTrace) {
            consumed = true;
            AppLogger().error(
              '[UnityBridge] synchronous ingress failed',
              error: error,
              stackTrace: stackTrace,
            );
          }
        }
        final envelopeReceiver = _envelopeReceiver;
        if (envelopeReceiver != null) {
          try {
            envelopeReceiver(
              UnityIngressMessage(
                message: message,
                dartReceivedAtMs: receivedAtMs,
                nativeEvidence: evidence,
              ),
            );
          } catch (error, stackTrace) {
            AppLogger().error(
              '[UnityBridge] synchronous ingress failed',
              error: error,
              stackTrace: stackTrace,
            );
          }
        }
        final receiver = _ingressReceiver;
        if (receiver != null) {
          try {
            receiver(message, receivedAtMs);
          } catch (error, stackTrace) {
            AppLogger().error(
              '[UnityBridge] synchronous ingress failed',
              error: error,
              stackTrace: stackTrace,
            );
          }
        }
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
        if (!consumed) {
          _storyIngressController.add(UnityIngressMessage(message: message,
            dartReceivedAtMs: receivedAtMs, nativeEvidence: evidence));
          _messageController.add(message);
        }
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
    clearIngressReceiver();
    _channel.setMethodCallHandler(null);
    _messageController.close();
    _storyIngressController.close();
  }
}

@Riverpod(keepAlive: true)
UnityBridge unityBridge(Ref ref) {
  final bridge = UnityBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
}
