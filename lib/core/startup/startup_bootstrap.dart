import '../logging/app_logger.dart';

/// 协调单次应用启动中可降级的初始化步骤。
///
/// 同一启动会话的重复触发会复用第一次 Future，避免重复初始化 Unity。
class StartupBootstrap {
  StartupBootstrap({required Future<void> Function() prepareUnity})
    : _prepareUnity = prepareUnity;

  final Future<void> Function() _prepareUnity;
  Future<void>? _unityPreparation;

  Future<void> prepareUnityOnce() {
    return _unityPreparation ??= _runUnityPreparation();
  }

  Future<void> _runUnityPreparation() async {
    try {
      await _prepareUnity();
    } catch (error, stackTrace) {
      AppLogger().warning('Unity init failed during app startup.');
      AppLogger().error(
        'Unity init exception',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
