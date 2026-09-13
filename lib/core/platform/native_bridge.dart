import 'package:flutter/services.dart';

import '../logging/app_logger.dart';

/// MethodChannel bridge for native platform communication.
class NativeBridge {
  static const _channel = MethodChannel('com.omao/native');

  Future<void> switchToUnity() async {
    await _channel.invokeMethod('switchToUnity');
  }

  Future<void> switchToFlutter() async {
    await _channel.invokeMethod('switchToFlutter');
  }

  Future<void> initUnityEngine() async {
    await _channel.invokeMethod('initUnityEngine');
  }

  /// Attempts the optional startup prewarm without blocking Flutter startup.
  ///
  /// Explicit story-entry flows keep using [initUnityEngine], so they can turn
  /// a native failure into a user-visible, retryable error. Startup prewarm is
  /// only an optimization and must degrade when the host channel is absent.
  Future<bool> tryInitUnityEngine() async {
    try {
      await initUnityEngine();
      return true;
    } on MissingPluginException catch (error, stackTrace) {
      AppLogger().warning('Unity prewarm is unavailable on this platform.');
      AppLogger().debug('$error\n$stackTrace');
      return false;
    } on PlatformException catch (error, stackTrace) {
      AppLogger().warning(
        'Unity prewarm failed: ${error.message ?? error.code}',
      );
      AppLogger().debug('$stackTrace');
      return false;
    }
  }

  Future<void> destroyUnityEngine() async {
    await _channel.invokeMethod('destroyUnityEngine');
  }
}
