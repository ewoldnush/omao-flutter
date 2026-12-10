import 'package:flutter/services.dart';

import '../logging/app_logger.dart';
import 'unity_host_protocol.dart';

export 'unity_host_protocol.dart' show UnityHostHandshake;

/// MethodChannel bridge for native platform communication.
class NativeBridge {
  static const _channel = MethodChannel('com.omao/native');

  /// Reserves a host cycle before Unity is started. The returned token is
  /// host-generated and must be checked against the local entry operation.
  Future<UnityHostHandshake> beginUnityVisit(String entryOperationId) async {
    final request = UnityHostEntryRequest(entryOperationId);
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'beginUnityVisit',
      request.toMap(),
    );
    if (result == null) {
      throw const FormatException('Invalid Unity host handshake');
    }
    return UnityHostHandshake.fromMap(
      result,
      expectedEntryOperationId: request.entryOperationId,
    );
  }

  Future<void> cancelUnityVisit(String entryOperationId) =>
      _channel.invokeMethod<void>(
        'cancelUnityVisit',
        UnityHostEntryRequest(entryOperationId).toMap(),
      );

  /// Displays the exact host cycle reserved by [beginUnityVisit].
  Future<void> showUnityVisit(String entryOperationId) =>
      _channel.invokeMethod<void>(
        'showUnityVisit',
        UnityHostEntryRequest(entryOperationId).toMap(),
      );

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
