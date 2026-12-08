import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Shared transport for the typed multi-product overlay adapter.
class BackgroundDeviceControlBridge {
  static const _channel = MethodChannel('com.omao/background_control');

  BackgroundDeviceControlBridge() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  Future<Object?> Function(MethodCall call)? multiProductHandler;

  Future<T?> invokeMultiProduct<T>(String method, Object? arguments) {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return Future<T?>.error(UnsupportedError('Android overlay unavailable'));
    }
    return _channel.invokeMethod<T>(method, arguments);
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    final handler = multiProductHandler;
    return handler == null ? false : handler(call);
  }

  void dispose() {
    multiProductHandler = null;
    _channel.setMethodCallHandler(null);
  }
}
