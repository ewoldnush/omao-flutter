import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../bridges/unity_device/story_unity_device_bridge.dart';
import '../../../../bridges/unity_device/unity_device_bridge.dart'
    show storyUnityDeviceBridgeProvider;
import '../../../../core/logging/app_logger.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../application/providers/story_providers.dart';
import '../../application/services/story_bridge_service.dart';
import '../../application/services/story_control_lease_coordinator.dart';
import '../../application/services/story_entry_gate.dart';
import '../../application/services/story_unity_sync_coordinator.dart';
import '../../domain/models/story_catalog.dart';

/// 剧情入口：进入即启动 Unity 剧情模块（命运航线页面由 Unity 自己渲染）。
///
/// Flutter 侧只做以下事情：
///   1. 预热 Unity 引擎
///   2. 发送 enterScene 消息
///   3. 切换到 Unity 容器
///   4. 监听 requestExit，退出时返回上一页
class StoryScreen extends ConsumerStatefulWidget {
  const StoryScreen({
    super.key,
    this.initialCharacterId = '',
    this.initialSceneId = '',
    this.initialStoryId = '',
    this.autoLaunch = true,
  });

  final String initialCharacterId;
  final String initialSceneId;
  final String initialStoryId;
  final bool autoLaunch;

  @override
  ConsumerState<StoryScreen> createState() => _StoryScreenState();
}

class _StoryScreenState extends ConsumerState<StoryScreen> {
  late final StoryBridgeService _bridge;
  late final StoryControlLeaseCoordinator _controlLeaseCoordinator;
  late final StoryUnityDeviceBridge _deviceBridge;
  StoryControlLease? _controlLease;
  bool _launching = true;
  bool _checkingGate = true;
  String? _errorText;
  bool _unityVisible = false;
  bool _exitRequested = false;

  @override
  void initState() {
    super.initState();

    _bridge = ref.read(storyBridgeServiceProvider);
    _controlLeaseCoordinator = ref.read(storyControlLeaseCoordinatorProvider);
    _deviceBridge = ref.read(storyUnityDeviceBridgeProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_enterWithGate());
    });
  }

  @override
  void dispose() {
    final lease = _controlLease;
    _controlLease = null;
    if (lease != null) {
      unawaited(_releaseLeaseAndReturnToFlutter(lease));
    } else if (_unityVisible) {
      unawaited(
        _bridge.exitScene(notifyUnity: true, releaseStoryControl: false,
          canFinishExit: () => _controlLeaseCoordinator.currentLease == null),
      );
    }
    super.dispose();
  }

  StoryCatalogEntry? _resolveEntry() {
    // 若上层传了 storyId，查找对应条目；否则返回 null（走主页菜单）
    if (widget.initialStoryId.isNotEmpty) {
      for (final e in StoryCatalog.entries) {
        if (e.storyId == widget.initialStoryId) return e;
      }
    }
    return null;
  }

  Future<void> _enterWithGate() async {
    final passed = await StoryEntryGate.check(context, ref);
    if (!mounted) return;
    if (!passed) {
      setState(() {
        _checkingGate = false;
        _launching = false;
      });
      if (context.canPop()) {
        context.pop();
      }
      return;
    }

    setState(() => _checkingGate = false);
    await _launch();
  }

  Future<void> _launch() async {
    final entry = _resolveEntry();
    setState(() {
      _launching = true;
      _errorText = null;
    });

    StoryControlLease? lease;
    StoryControlLease? registeredLease;
    try {
      lease = await _controlLeaseCoordinator.acquire(
        onRegistered: (registered) {
          if (!mounted || _exitRequested) {
            throw StateError('剧情页面已退出');
          }
          final visit = UnityDeviceVisit(
            sessionGeneration: registered.sessionGeneration,
            token: registered.token,
          );
          if (!_deviceBridge.beginVisit(visit)) {
            throw StateError('剧情 visit 已失效');
          }
          registeredLease = registered;
          _controlLease = registered;
        },
      );
      if (lease == null) {
        throw StateError('当前账号会话不可用，无法进入剧情');
      }
      if (!mounted || _exitRequested || _controlLease?.token != lease.token) {
        return;
      }
      final visit = UnityDeviceVisit(
        sessionGeneration: lease.sessionGeneration,
        token: lease.token,
      );
      if (entry != null) {
        // Deep link with specific story — enter directly
        await _bridge.enterScene(
          characterId: entry.characterId,
          sceneId: entry.sceneId,
          storyId: entry.storyId,
          unityStoryId: entry.unityStoryId,
          permissions: [entry.permission],
        );
      } else {
        // Default entry — show Unity story main page (hero + chapter menu)
        await _bridge.showStoryMenu();
      }
      final markedShown = await _controlLeaseCoordinator.markUnityShown(
        lease.token,
      );
      if (!markedShown) {
        throw StateError('剧情控制租约在 Unity 显示期间失效');
      }
      _deviceBridge.confirmShown(visit);
      if (!mounted) {
        await _releaseLeaseAndReturnToFlutter(lease);
        return;
      }
      setState(() {
        _launching = false;
        _unityVisible = true;
      });
    } catch (error, stackTrace) {
      if (lease != null) {
        try {
          await _releaseLeaseAndReturnToFlutter(lease);
        } catch (cleanupError, cleanupStackTrace) {
          AppLogger().error(
            '[Story] launch cleanup failed',
            error: cleanupError,
            stackTrace: cleanupStackTrace,
          );
        }
      } else if (registeredLease != null) {
        final registered = registeredLease!;
        if (_controlLease?.token == registered.token) _controlLease = null;
        _deviceBridge.endVisit(
          UnityDeviceVisit(
            sessionGeneration: registered.sessionGeneration,
            token: registered.token,
          ),
        );
      }
      AppLogger().error(
        '[Story] launch failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() {
        _launching = false;
        _unityVisible = false;
        _errorText = '进入剧情失败：$error';
      });
      OmaoToast.show(context, '进入剧情失败', isSuccess: false);
    }
  }

  Future<void> _releaseLeaseAndReturnToFlutter(StoryControlLease lease) async {
    if (_controlLease?.token == lease.token) _controlLease = null;
    _deviceBridge.endVisit(
      UnityDeviceVisit(
        sessionGeneration: lease.sessionGeneration,
        token: lease.token,
      ),
    );
    final released = await _controlLeaseCoordinator.release(
      lease.token,
      reason: 'flutter-story-route-exit',
    );
    if (!released || _controlLeaseCoordinator.currentLease != null) return;
    await _bridge.exitScene(notifyUnity: true, releaseStoryControl: false,
      canFinishExit: () => _controlLeaseCoordinator.currentLease == null);
  }

  @override
  Widget build(BuildContext context) {
    // Keep the app-level Unity coordinator alive for this route. The route
    // reacts only to its Flutter exit event and never subscribes to the raw
    // Unity broadcast stream.
    ref.watch(storyUnitySyncCoordinatorProvider);
    ref.listen<int>(storyUnityExitRequestProvider, (previous, next) {
      if (previous == next || _exitRequested || !mounted) return;
      _exitRequested = true;
      _controlLease = null;
      setState(() => _unityVisible = false);
      if (context.mounted && context.canPop()) {
        context.pop();
      }
    });
    // 所有业务由 Unity 渲染；此页面只在启动期/失败态显示覆盖层
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/figma/background/story_entrance_bg.png',
            fit: BoxFit.cover,
          ),
          SafeArea(
            child: Center(
              child:
                  _checkingGate || _launching
                      ? const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: Colors.white),
                          SizedBox(height: 16),
                          Text(
                            '正在加载剧情…',
                            style: TextStyle(color: Colors.white, fontSize: 14),
                          ),
                        ],
                      )
                      : _errorText != null
                      ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _errorText!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                height: 1.5,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                TextButton(
                                  onPressed: () {
                                    if (context.mounted && context.canPop()) {
                                      context.pop();
                                    }
                                  },
                                  child: const Text(
                                    '返回',
                                    style: TextStyle(color: Colors.white70),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                ElevatedButton(
                                  onPressed: () => unawaited(_launch()),
                                  child: const Text('重试'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      )
                      : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}
