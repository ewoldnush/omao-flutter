import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_bridge.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../application/providers/story_providers.dart';
import '../../application/services/story_bridge_service.dart';
import '../../application/services/story_entry_gate.dart';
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
  StreamSubscription<UnityMessage>? _unityMessageSubscription;
  bool _launching = true;
  bool _checkingGate = true;
  String? _errorText;
  bool _unityVisible = false;
  bool _exitRequested = false;

  @override
  void initState() {
    super.initState();

    _bridge = ref.read(storyBridgeServiceProvider);
    final unityBridge = ref.read(unityBridgeProvider);
    _unityMessageSubscription = unityBridge.messages.listen(
      _handleUnityMessage,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_enterWithGate());
    });
  }

  @override
  void dispose() {
    _unityMessageSubscription?.cancel();
    if (_unityVisible) {
      unawaited(_bridge.exitScene(notifyUnity: true));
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

  Future<void> _handleUnityMessage(UnityMessage message) async {
    if (!mounted) return;
    if (message.type != UnityToFlutterMessages.requestExit || _exitRequested) {
      return;
    }

    _exitRequested = true;
    // The native host has already made Flutter visible for a Unity-originated
    // exit. Await the shared bridge transaction so story's BLE exclusivity is
    // released before this route disappears.
    await _bridge.exitScene(notifyUnity: false);
    if (!mounted) return;
    setState(() => _unityVisible = false);
    if (context.mounted && context.canPop()) {
      context.pop();
    }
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

    try {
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
      if (!mounted) return;
      setState(() {
        _launching = false;
        _unityVisible = true;
      });
    } catch (error, stackTrace) {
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

  @override
  Widget build(BuildContext context) {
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
