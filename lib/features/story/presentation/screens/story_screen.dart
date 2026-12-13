import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../bridges/unity_device/story_unity_device_bridge.dart';
import '../../../../bridges/unity_device/unity_communication_coordinator.dart';
import '../../../../bridges/unity_device/unity_device_bridge.dart'
    show storyUnityDeviceBridgeProvider;
import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/story_data_dispatch.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../application/providers/story_providers.dart';
import '../../application/services/story_bridge_service.dart';
import '../../application/services/story_control_lease_coordinator.dart';
import '../../application/services/story_entry_gate.dart';
import '../../application/services/story_entry_coordinator.dart';
import '../../application/services/story_unity_sync_coordinator.dart';
import '../../application/services/story_scene_fault_coordinator.dart';
import '../../application/services/story_scene_coordinator.dart';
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

class _StoryScreenState extends ConsumerState<StoryScreen> with WidgetsBindingObserver {
  StoryBridgeService? _bridge;
  SessionLease? _entrySession;
  int _attempt = 0;
  late final StoryEntryCoordinator _entryCoordinator;
  StoryEntryHandle? _entryHandle;
  late final StoryControlLeaseCoordinator _controlLeaseCoordinator;
  late final StorySceneFaultCoordinator _faultCoordinator;
  late final StoryUnityDeviceBridge _deviceBridge;
  StoryControlLease? _controlLease;
  bool _launching = true;
  bool _checkingGate = true;
  String? _errorText;
  bool _unityVisible = false;
  bool _exitRequested = false;
  Completer<void>? _foregroundWait;
  StorySceneFault? _retryingFault;
  StoryEntryTarget? _retryTarget;
  bool _showSceneFaultFor(StoryControlLease lease) {
    final fault = _faultCoordinator.fault;
    if (fault == null || fault.sessionGeneration != lease.sessionGeneration || fault.visitToken != lease.token) return false;
    if (_controlLease?.token == lease.token && _controlLease?.sessionGeneration == lease.sessionGeneration) {
      _controlLease = null;
    }
    if (mounted) setState(() { _checkingGate = false; _launching = false; });
    return true;
  }
  bool get _appForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _entryCoordinator = ref.read(storyEntryCoordinatorProvider);
    ref.read(storyEntryBindingPublisherProvider);
    _controlLeaseCoordinator = ref.read(storyControlLeaseCoordinatorProvider);
    _faultCoordinator = ref.read(storySceneFaultCoordinatorProvider);
    _deviceBridge = ref.read(storyUnityDeviceBridgeProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final fault = ref.read(storySceneFaultCoordinatorProvider).fault;
      final session = ref.read(sessionLifecycleProvider).activeLease;
      if (fault != null && session?.generation == fault.sessionGeneration) {
        _entrySession = session;
        setState(() { _checkingGate = false; _launching = false; });
        return;
      }
      unawaited(_enterWithGate());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_retryingFault != null) _faultCoordinator.cancelRetry();
    if (_foregroundWait?.isCompleted == false) _foregroundWait!.complete();
    _attempt++;
    final handle = _entryHandle;
    if (handle != null) _entryCoordinator.cancel(handle);
    final lease = _controlLease;
    _controlLease = null;
    if (lease != null) {
      unawaited(_releaseLeaseAndReturnToFlutter(lease));
    } else if (_unityVisible && _bridge != null) {
      unawaited(
        _bridge!
            .exitScene(
              notifyUnity: false,
              releaseStoryControl: false,
              canFinishExit:
                  () => _controlLeaseCoordinator.currentLease == null,
            )
            .catchError((Object error, StackTrace stack) {
              AppLogger().error(
                '[Story] local exit failed',
                error: error,
                stackTrace: stack,
              );
            }),
      );
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _foregroundWait?.isCompleted == false) {
      _foregroundWait!.complete();
    }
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

  Future<void> _enterWithGate({bool retry = false, StoryEntryTarget? targetOverride}) async {
    if (!mounted || _exitRequested) return;
    final session =
        retry ? _entrySession : ref.read(sessionLifecycleProvider).activeLease;
    if (!retry) _entrySession = session;
    if (retry && (session == null || !session.isCurrent)) {
      setState(() {
        _errorText = '账号会话已失效，请返回后重试';
      });
      return;
    }
    if (retry) {
      setState(() {
        _checkingGate = true;
        _launching = true;
        _errorText = null;
      });
    }
    final attempt = ++_attempt;
    final targetEntry = _resolveEntry();
    final handle = _entryCoordinator.begin(
      targetOverride ?? _retryTarget ?? StoryEntryTarget(
        characterId: targetEntry?.characterId ?? '',
        sceneId: targetEntry?.sceneId ?? '',
        storyId: targetEntry?.storyId ?? '',
        unityStoryId: targetEntry?.unityStoryId,
        permission: targetEntry?.permission,
      ),
    );
    if (handle == null ||
        session == null ||
        handle.session.generation != session.generation) {
      if (handle != null) _entryCoordinator.cancel(handle);
      if (mounted) {
        setState(() {
          _checkingGate = false;
          _launching = false;
          _errorText = '账号会话已失效，请返回后重试';
        });
      }
      return;
    }
    _entryHandle = handle;
    AppLogger().unityEntry('story screen gate start');
    final passed = await StoryEntryGate.check(
      context,
      ref,
      isCurrent:
          () =>
              mounted &&
              !_exitRequested &&
              attempt == _attempt &&
              session.isCurrent &&
              _entryCoordinator.isCurrent(handle),
    );
    AppLogger().unityEntry(
      'story screen gate complete passed=$passed mounted=$mounted',
    );
    if (!mounted || attempt != _attempt || _exitRequested) return;
    if (session.isCurrent && !_entryCoordinator.isCurrent(handle)) return;
    if (!session.isCurrent) {
      setState(() {
        _checkingGate = false;
        _launching = false;
        _errorText = '账号会话已失效，请返回后重试';
      });
      return;
    }
    if (!passed) {
      setState(() {
        _checkingGate = false;
        _launching = false;
      });
      if (_retryingFault != null) {
        _retryingFault = null;
        ref.read(storySceneFaultCoordinatorProvider).cancelRetry();
      } else if (context.canPop()) {
        context.pop();
      }
      return;
    }

    while (!_appForeground) {
      _foregroundWait = Completer<void>();
      await _foregroundWait!.future;
      _foregroundWait = null;
      if (!mounted || _exitRequested || attempt != _attempt ||
          !session.isCurrent || !_entryCoordinator.owns(handle)) return;
      if (!_entryCoordinator.isCurrent(handle)) throw StateError('剧情宿主准入超时，请重试');
    }

    if (!_entryCoordinator.acceptGate(handle)) return;
    setState(() => _checkingGate = false);
    await _launch();
  }

  Future<void> _launch() async {
    final session = _entrySession;
    final handle = _entryHandle;
    final attempt = ++_attempt;
    if (!mounted ||
        _exitRequested ||
        session == null ||
        !session.isCurrent ||
        handle == null ||
        !_entryCoordinator.isCurrent(handle)) {
      return;
    }
    final entry = handle.target;
    final directScene = entry.storyId.isNotEmpty;
    AppLogger().unityEntry('story launch start directScene=$directScene');
    setState(() {
      _launching = true;
      _errorText = null;
    });

    StoryControlLease? lease;
    StoryControlLease? registeredLease;
    StorySceneTask? sceneTask;
    try {
      // Resolve a live account-scoped binding before reserving a host visit.
      final registry = ref.read(storyDataBindingRegistryProvider);
      try {
        ref.read(storyEntryDataBindingProvider);
      } catch (error, stack) {
        registry.fail(error, stack);
        // Storage may still be loading. The app-owned publisher will register
        // the current binding when Storage becomes available.
      }
      final initialBinding = await _entryCoordinator.waitForBinding(
        handle,
        registry,
      );
      if (!mounted ||
          _exitRequested ||
          attempt != _attempt ||
          !_entryCoordinator.owns(handle)) {
        return;
      }
      if (initialBinding == null) {
        throw StateError('剧情数据准备超时，请重试');
      }
      final admission = await _entryCoordinator.waitForAdmission(
        handle, _controlLeaseCoordinator.queryAdmission,
      );
      if (!mounted || _exitRequested || attempt != _attempt ||
          !session.isCurrent || !_entryCoordinator.owns(handle)) return;
      if (!_entryCoordinator.isCurrent(handle)) throw StateError('剧情宿主准入超时，请重试');
      lease = await _controlLeaseCoordinator.acquire(
        reuseExisting: false,
        admission: admission,
        onRegistered: (registered) {
          if (!mounted ||
              _exitRequested ||
              attempt != _attempt ||
              !session.isCurrent ||
              !_entryCoordinator.isCurrent(handle) ||
              registered.sessionGeneration != session.generation) {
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
        throw StateError(
          _controlLeaseCoordinator.exitChannelBusy
              ? '剧情退出处理未完成，请稍后重试'
              : '剧情入口正在结束或账号会话不可用，请重试',
        );
      }
      final faultCoordinator = ref.read(storySceneFaultCoordinatorProvider);
      if (_retryingFault != null && identical(faultCoordinator.fault, _retryingFault)) {
        faultCoordinator.clear();
      }
      _retryingFault = null;
      AppLogger().unityEntry(
        'story lease acquired generation=${lease.sessionGeneration} visit=${lease.token}',
      );
      if (!mounted ||
          _exitRequested ||
          attempt != _attempt ||
          !session.isCurrent ||
          !_entryCoordinator.isCurrent(handle) ||
          lease.sessionGeneration != session.generation ||
          _controlLease?.token != lease.token) {
        await _releaseLeaseAndReturnToFlutter(lease);
        return;
      }
      // Startup is owned by the attempt, not by the storage-scoped service.
      // A replacement service can be attached once the same host call returns.
      _bridge = initialBinding.service;
      final leaseOwner = _controlLeaseCoordinator;
      final leaseToken = lease.token;
      final leaseGeneration = lease.sessionGeneration;
      final scenes = ref.read(storySceneCoordinatorProvider);
      if (directScene) {
        final entryOwner = _entryCoordinator;
        sceneTask = scenes.accept(
          visit: (sessionGeneration: leaseGeneration, visitToken: leaseToken),
          target: entry, requestKey: handle.id,
          isValid: () => session.isCurrent && entryOwner.owns(handle) &&
              leaseOwner.currentLease?.token == leaseToken &&
              leaseOwner.currentLease?.sessionGeneration == leaseGeneration,
          entryDeadlineMs: handle.deadlineMs!,
        );
        if (_showSceneFaultFor(lease)) return;
      }
      StorySceneTask? currentSceneForVisit() {
        final candidate = scenes.current;
        return candidate != null && candidate.visit.sessionGeneration == leaseGeneration &&
            candidate.visit.visitToken == leaseToken ? candidate : null;
      }
      final starting = _entryCoordinator.startHost(
        handle,
        initialBinding.service.startupOperations,
        isVisitCurrent:
            () =>
                leaseOwner.currentLease?.token == leaseToken &&
                leaseOwner.currentLease?.sessionGeneration == leaseGeneration &&
                (currentSceneForVisit() == null || scenes.isCurrent(currentSceneForVisit()!)),
      );
      final startup = await starting;
      sceneTask = currentSceneForVisit();
      if (_showSceneFaultFor(lease)) return;
      if (!mounted ||
          _exitRequested ||
          attempt != _attempt ||
          !session.isCurrent ||
          !_entryCoordinator.owns(handle) ||
          _controlLease?.token != lease.token) {
        await _releaseLeaseAndReturnToFlutter(lease);
        return;
      }
      if (startup.status == StoryEntryStatus.failed) {
        if (sceneTask != null) {
          scenes.failTask(sceneTask, StorySceneFailure.hostStartupFailed);
          if (_showSceneFaultFor(lease)) return;
        }
        Error.throwWithStackTrace(startup.error!, startup.stackTrace!);
      }
      if (startup.status == StoryEntryStatus.cancelled ||
          !_entryCoordinator.isCurrent(handle)) {
        await _releaseLeaseAndReturnToFlutter(lease);
        if (mounted && !_exitRequested && attempt == _attempt) {
          setState(() {
            _launching = false;
            _errorText = '剧情进入已取消，请重试';
          });
        }
        return;
      }
      _entryCoordinator.recordLaunchAccepted(handle);
      // Resolve the current binding again after startup, which may have crossed
      // a same-account storage replacement. Never replay host startup.
      try {
        ref.read(storyEntryDataBindingProvider);
      } catch (error, stack) {
        registry.fail(error, stack);
        // The registry is republished when the current storage becomes ready.
      }
      final bindingWait = _entryCoordinator.waitForBinding(handle, registry);
      final binding = await bindingWait;
      if (_showSceneFaultFor(lease)) return;
      if (!mounted ||
          _exitRequested ||
          attempt != _attempt ||
          !_entryCoordinator.owns(handle) ||
          _controlLease?.token != lease.token) {
        await _releaseLeaseAndReturnToFlutter(lease);
        return;
      }
      if (binding == null) throw StateError('剧情数据准备超时，请重试');
      final bridge = binding.service;
      _bridge = bridge;
      sceneTask = currentSceneForVisit();
      final initialSceneTarget = sceneTask?.target;
      final result =
          initialSceneTarget == null
              ? bridge.acceptStartedMenu()
              : bridge.acceptStartedScene(
                characterId: initialSceneTarget.characterId,
                sceneId: initialSceneTarget.sceneId,
                storyId: initialSceneTarget.storyId,
                unityStoryId: initialSceneTarget.unityStoryId,
                permissions: [if (initialSceneTarget.permission != null) initialSceneTarget.permission!],
              );
      AppLogger().unityEntry(
        'story launch result=${result.status.name} generation=${lease.sessionGeneration} visit=${lease.token}',
      );
      if (!mounted ||
          _exitRequested ||
          attempt != _attempt ||
          !session.isCurrent ||
          !_entryCoordinator.owns(handle) ||
          _controlLease?.token != lease.token ||
          result.status == StoryEntryStatus.cancelled) {
        await _releaseLeaseAndReturnToFlutter(lease);
        if (mounted &&
            !_exitRequested &&
            attempt == _attempt &&
            _entryCoordinator.owns(handle)) {
          setState(() {
            _launching = false;
            _errorText = '剧情进入已取消，请重试';
          });
        }
        return;
      }
      if (result.status == StoryEntryStatus.failed) {
        Error.throwWithStackTrace(result.error!, result.stackTrace!);
      }
      // Both paths require matched presentation, readiness and a closed relay.
      final communication = ref.read(unityDeviceCommunicationProvider);
      final visit = UnityDeviceVisit(
        sessionGeneration: lease.sessionGeneration,
        token: lease.token,
      );
      final readyCancellation = Future.any<void>([handle.cancelled, handle.failed]);
      final waitingReady = communication.waitForEntryReady(visit, handle.deadlineMs!, readyCancellation);
      var ready = await waitingReady;
      if (_showSceneFaultFor(lease)) return;
      while (ready && _entryCoordinator.isCurrent(handle)) {
        final currentScene = currentSceneForVisit();
        sceneTask = currentScene;
        if (currentScene == null) break;
        final sceneCancellation = Future.any<void>([readyCancellation, currentScene.ended]);
        final delivered = await scenes.prepareAndRelayWithBinding(currentScene, registry,
          waitUntilRelayReady: () => communication.waitForEntryReady(visit, handle.deadlineMs!, sceneCancellation),
          canRelay: () => communication.isEntryReadyFor(visit));
        if (_showSceneFaultFor(lease)) return;
        if (!identical(currentSceneForVisit(), currentScene)) continue;
        _entryCoordinator.recordBootstrap(handle,
          attempted: currentScene.platformSubmission != StoryPlatformSubmission.notStarted,
          relayed: delivered);
        ready = delivered && _entryCoordinator.isCurrent(handle);
        if (ready && !communication.isEntryReadyFor(visit)) {
          ready = await communication.waitForEntryReady(visit, handle.deadlineMs!, sceneCancellation);
          if (!identical(currentSceneForVisit(), currentScene) && _entryCoordinator.isCurrent(handle)) {
            ready = true;
            continue;
          }
        }
        break;
      }
      if (!ready && sceneTask != null && _entryCoordinator.owns(handle) && session.isCurrent) {
        scenes.failTask(sceneTask, StorySceneFailure.hostStartupFailed);
        if (_showSceneFaultFor(lease)) return;
      }
      if (ready &&
          mounted &&
          !_exitRequested &&
          attempt == _attempt &&
          session.isCurrent &&
          _entryCoordinator.isCurrent(handle) &&
          _controlLease?.token == lease.token &&
          leaseOwner.currentLease?.token == leaseToken &&
          leaseOwner.currentLease?.sessionGeneration == leaseGeneration) {
        if (!_entryCoordinator.markCompleted(handle, requiresBootstrap: sceneTask != null)) return;
        if (!communication.markEntryCompleted(visit)) return;
        setState(() {
          _launching = false;
          _unityVisible = true;
        });
        return;
      }
      final timedOut = true;
      if (!timedOut ||
          !mounted ||
          _exitRequested ||
          attempt != _attempt ||
          !_entryCoordinator.owns(handle)) {
        if (_controlLease?.token == lease.token) {
          await _releaseLeaseAndReturnToFlutter(lease);
        }
        return;
      }
      await _releaseLeaseAndReturnToFlutter(lease);
      if (!mounted ||
          _exitRequested ||
          attempt != _attempt ||
          !_entryCoordinator.owns(handle)) {
        return;
      }
      if (_retryingFault != null) {
        _retryingFault = null;
        ref.read(storySceneFaultCoordinatorProvider).cancelRetry();
      }
      setState(() {
        _launching = false;
        _errorText = '剧情启动超时或通信失败，请重试';
      });
    } catch (error, stackTrace) {
      AppLogger().unityEntry(
        'story launch failed errorType=${error.runtimeType}',
      );
      if (lease != null && sceneTask != null && mounted && !_exitRequested &&
          attempt == _attempt && session.isCurrent && _entryCoordinator.owns(handle)) {
        ref.read(storySceneCoordinatorProvider).failTask(sceneTask, StorySceneFailure.hostStartupFailed);
        if (_showSceneFaultFor(lease)) return;
      }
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
      if (!mounted ||
          attempt != _attempt ||
          _exitRequested ||
          !_entryCoordinator.owns(handle)) {
        return;
      }
      if (_retryingFault != null) {
        _retryingFault = null;
        ref.read(storySceneFaultCoordinatorProvider).cancelRetry();
      }
      setState(() {
        _launching = false;
        _unityVisible = false;
        _errorText = '进入剧情失败：$error';
      });
      OmaoToast.show(context, '进入剧情失败', isSuccess: false);
    }
  }

  Future<void> _releaseLeaseAndReturnToFlutter(StoryControlLease lease) async {
    if (_controlLease?.token == lease.token &&
        _controlLease?.sessionGeneration == lease.sessionGeneration) _controlLease = null;
    // Invalidate the local Story task before starting the independent terminal.
    if (_controlLeaseCoordinator.currentLease?.token == lease.token &&
        _controlLeaseCoordinator.currentLease?.sessionGeneration == lease.sessionGeneration) {
      unawaited(
        _bridge
            ?.exitScene(notifyUnity: false, releaseStoryControl: false)
            .catchError((Object error, StackTrace stack) {
              AppLogger().error(
                '[Story] local exit failed',
                error: error,
                stackTrace: stack,
              );
            }),
      );
    }
    _deviceBridge.endVisit(
      UnityDeviceVisit(
        sessionGeneration: lease.sessionGeneration,
        token: lease.token,
      ),
    );
    final released = await _controlLeaseCoordinator.release(
      lease.token,
      reason: 'flutter-story-route-exit',
      sessionGeneration: lease.sessionGeneration,
    );
    if (!released || _controlLeaseCoordinator.currentLease != null) return;
    // Native finish is owned by the app-lifetime lease callback.
  }

  @override
  Widget build(BuildContext context) {
    // Keep the app-level Unity coordinator alive for this route. The route
    // reacts only to its Flutter exit event and never subscribes to the raw
    // Unity broadcast stream.
    ref.watch(storyUnitySyncCoordinatorProvider);
    final faultCoordinator = ref.watch(storySceneFaultCoordinatorProvider);
    final fault = faultCoordinator.fault;
    final ownsFault = fault != null && _entrySession?.generation == fault.sessionGeneration &&
        (_entryHandle == null || _entryHandle!.id == fault.attemptId ||
          identical(_retryingFault, fault) || identical(_retryTarget, fault.target));
    final showFault = ownsFault && _retryingFault == null;
    if (fault != null && showFault && faultCoordinator.canPresentError && !faultCoordinator.errorVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) faultCoordinator.markPresented(fault);
      });
    }
    ref.listen<({int sessionGeneration, int visitToken})?>(storyUnityVisitExitProvider, (previous, next) {
      final lease = _controlLease;
      if (next == null || previous == next || _exitRequested || !mounted || lease == null ||
          lease.token != next.visitToken || lease.sessionGeneration != next.sessionGeneration) return;
      _exitRequested = true;
      _attempt++;
      final handle = _entryHandle;
      if (handle != null) _entryCoordinator.cancel(handle);
      _controlLease = null;
      setState(() => _unityVisible = false);
      if (context.mounted && ModalRoute.of(context)?.isCurrent == true && context.canPop()) context.pop();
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
                  showFault && !faultCoordinator.canPresentError
                      ? const CircularProgressIndicator(color: Colors.white)
                      : showFault
                      ? StorySceneFaultView(canRetry: faultCoordinator.canRetry, initialEntry: fault!.initialEntry,
                        onBack: () { if (context.canPop()) context.pop(); },
                        onRetry: () {
                          final selected = faultCoordinator.fault;
                          if (selected == null || !faultCoordinator.canRetry) return;
                          if (!faultCoordinator.beginRetry(selected)) return;
                          setState(() { _retryingFault = selected; _retryTarget = selected.target; });
                          unawaited(_enterWithGate(retry: true, targetOverride: selected.target));
                        })
                      : _checkingGate || _launching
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
                                  onPressed:
                                      () => unawaited(
                                        _enterWithGate(retry: true),
                                      ),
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

/// Persistent Flutter error for a failed scene transition.
class StorySceneFaultView extends StatelessWidget {
  const StorySceneFaultView({super.key, required this.canRetry, required this.onBack, required this.onRetry, this.initialEntry = false});
  final bool canRetry;
  final bool initialEntry;
  final VoidCallback onBack;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 32),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(initialEntry ? '进入剧情未完成，请重新进入剧情' : '切换剧情未完成，请重新进入剧情',
        textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 14)),
      if (!canRetry) const Padding(padding: EdgeInsets.only(top: 12),
        child: Text('剧情服务暂未恢复，请稍后重试', textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white70))),
      const SizedBox(height: 20),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        TextButton(onPressed: onBack, child: const Text('返回')),
        const SizedBox(width: 12),
        ElevatedButton(onPressed: canRetry ? onRetry : null, child: const Text('重试')),
      ]),
    ]),
  );
}
