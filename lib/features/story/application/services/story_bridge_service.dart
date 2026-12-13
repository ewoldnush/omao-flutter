import 'dart:async';
import 'dart:convert';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../domain/models/story_catalog.dart';
import '../../domain/models/story_checkpoint.dart';
import '../../domain/models/story_progress.dart';
import '../../domain/repositories/story_repository.dart';

enum StoryEntryStatus { launchAccepted, cancelled, failed }

typedef StoryCatalogProgressTarget = ({String storyId, String characterId, int? unityStoryId});

/// Captured synchronously before a checkpoint handler starts account writes.
final class StoryCheckpointProgressRequest {
  const StoryCheckpointProgressRequest({required this.isCurrent, required this.publish});
  final bool Function() isCurrent;
  final Future<bool> Function() publish;
}

class StoryEntryResult {
  const StoryEntryResult._(this.status, [this.error, this.stackTrace]);
  const StoryEntryResult.accepted() : this._(StoryEntryStatus.launchAccepted);
  const StoryEntryResult.cancelled() : this._(StoryEntryStatus.cancelled);
  const StoryEntryResult.failed(Object error, StackTrace stackTrace)
    : this._(StoryEntryStatus.failed, error, stackTrace);

  final StoryEntryStatus status;
  final Object? error;
  final StackTrace? stackTrace;
}

/// Stable startup callbacks captured before account-scoped data is replaced.
final class StoryStartupOperations {
  const StoryStartupOperations({
    required this.initialize,
    required this.pause,
    required this.show,
  });
  final Future<void> Function() initialize;
  final Future<void> Function()? pause;
  final Future<void> Function() show;
}

class StoryBridgeService {
  StoryBridgeService({
    required Stream<UnityMessage> unityMessages,
    required Future<void> Function(UnityMessage message) sendToUnity,
    required Future<void> Function() showUnity,
    required Future<void> Function() showFlutter,
    required Future<void> Function() initUnityEngine,
    required StoryRepository storyRepository,
    Future<void> Function()? pauseResonancePlayback,
    required void Function(String characterId, String storyId)
    invalidateStoryProgress,
    required void Function(String storyId) invalidateStoryCheckpoints,
    void Function()? onNextStoryAccepted,
    void Function(StoryCatalogEntry target)? onNextStoryScene,
    Future<bool> Function(List<StoryCatalogProgressTarget> targets)? onCatalogProgress,
    StoryCheckpointProgressRequest? Function(StoryCatalogProgressTarget target)? onCheckpointProgress,
    // Compatibility for historical isolated tests only; production must use
    // the identity-bearing scene and catalog dispatch callbacks.
    bool enableLegacyTestTransport = false,
    void Function(bool visible)? onUnitySurfaceVisibilityChanged,
    SessionLifecycle? sessionLifecycle,
    Object? Function()? currentVisit,
    bool listenToUnityMessages = true,
    StoryBridgeSessionState? sessionState,
  }) : _sendToUnity = ((message) {
         if ((!enableLegacyTestTransport || const bool.fromEnvironment('dart.vm.product')) &&
             (message.type == FlutterToUnityMessages.enterScene ||
             message.type == FlutterToUnityMessages.userProgress ||
             message.type == FlutterToUnityMessages.restoreUnlockProgress ||
             message.type == FlutterToUnityMessages.exitScene)) {
           return Future<void>.error(StateError('Unscoped Story data transport is disabled'));
         }
         return sendToUnity(message);
       }),
       _showUnity = showUnity,
       _showFlutter = showFlutter,
       _initUnityEngine = initUnityEngine,
       _storyRepository = storyRepository,
       _pauseResonancePlayback = pauseResonancePlayback,
       _invalidateStoryProgress = invalidateStoryProgress,
       _invalidateStoryCheckpoints = invalidateStoryCheckpoints,
       _onNextStoryAccepted = onNextStoryAccepted,
       _onNextStoryScene = onNextStoryScene,
       _onCatalogProgress = onCatalogProgress,
       _onCheckpointProgress = onCheckpointProgress,
       _enableLegacyTestTransport = enableLegacyTestTransport && !const bool.fromEnvironment('dart.vm.product'),
       _onUnitySurfaceVisibilityChanged = onUnitySurfaceVisibilityChanged,
       _sessionLifecycle = sessionLifecycle,
       _currentVisit = currentVisit,
       _sessionState = sessionState ?? StoryBridgeSessionState(),
       instanceId = ++_nextInstanceId {
    if (listenToUnityMessages) {
      _unitySubscription = unityMessages.listen(
        handleUnityMessage,
        onError: (Object error, StackTrace stackTrace) {
          AppLogger().error(
            '[Story] unity message stream error',
            error: error,
            stackTrace: stackTrace,
          );
        },
      );
    }
  }

  final Future<void> Function(UnityMessage message) _sendToUnity;
  final Future<void> Function() _showUnity;
  final Future<void> Function() _showFlutter;
  final Future<void> Function() _initUnityEngine;
  final StoryRepository _storyRepository;
  final Future<void> Function()? _pauseResonancePlayback;
  final void Function(String characterId, String storyId)
  _invalidateStoryProgress;
  final void Function(String storyId) _invalidateStoryCheckpoints;
  final void Function()? _onNextStoryAccepted;
  final void Function(StoryCatalogEntry target)? _onNextStoryScene;
  final Future<bool> Function(List<StoryCatalogProgressTarget> targets)? _onCatalogProgress;
  final StoryCheckpointProgressRequest? Function(StoryCatalogProgressTarget target)? _onCheckpointProgress;
  final bool _enableLegacyTestTransport;
  final void Function(bool visible)? _onUnitySurfaceVisibilityChanged;
  final SessionLifecycle? _sessionLifecycle;
  final Object? Function()? _currentVisit;
  final StoryBridgeSessionState _sessionState;

  static var _nextInstanceId = 0;

  /// Identifies this provider-owned instance in lifecycle diagnostics.
  final int instanceId;

  StreamSubscription<UnityMessage>? _unitySubscription;

  _StorySession? get _activeSession => _sessionState._activeSession;
  set _activeSession(_StorySession? value) {
    _sessionState._activeSession = value;
    _sessionState._sceneRevision++;
  }
  Future<void>? _exitInFlight;
  bool _storyControlActive = false;
  String? _lastAnimationState;

  String? get lastAnimationState => _lastAnimationState;
  int get unityVisitCount => _unityVisitCount;

  /// Tracks Unity surface visits for progress publishing.
  void onUnitySurfaceShown() {
    _unityVisitCount += 1;
  }

  int get _unityVisitCount => _sessionState._unityVisitCount;
  set _unityVisitCount(int value) => _sessionState._unityVisitCount = value;
  int? _configProgressPublishedVisit;
  int? _configProgressSyncingVisit;
  Future<bool>? _configProgressSyncInFlight;
  int _progressPublishEpoch = 0;
  int _sceneEntryGeneration = 0;
  bool _disposed = false;
  bool _bindingAvailable = true;
  bool _readFailed = false;
  Object? bindingFailure;
  StackTrace? bindingFailureStack;

  /// Revocation closes work already using this service. A later valid binding
  /// may reuse it only if no data read has failed.
  void setBindingAvailable(bool available) {
    if (_disposed || (available && _readFailed)) return;
    if (_bindingAvailable == available) return;
    _bindingAvailable = available;
    if (!available) {
      invalidateUserProgressPublishing(reason: 'data-binding-revoked');
    }
  }

  bool get bindingUsable => !_disposed && !_readFailed && _bindingAvailable;
  final _bindingObservers = <void Function(Object?, StackTrace?)>{};

  /// Observers belong to the synchronous binding registry, not a Provider Ref.
  void Function() observeBinding(void Function(Object?, StackTrace?) observer) {
    if (_disposed) {
      observer(null, null);
      return () {};
    }
    _bindingObservers.add(observer);
    return () => _bindingObservers.remove(observer);
  }

  Future<List<StoryCheckpoint>> _readCheckpoints(String storyId) async {
    final readEpoch = _progressPublishEpoch;
    try {
      return await _storyRepository.getCheckpoints(storyId);
    } catch (error, stack) {
      if (bindingUsable && readEpoch == _progressPublishEpoch) {
        _readFailed = true;
        bindingFailure = error;
        bindingFailureStack = stack;
        setBindingAvailable(false);
        for (final observer in List.of(_bindingObservers)) {
          observer(error, stack);
        }
      }
      rethrow;
    }
  }

  _SceneEntryGuard? _beginSceneEntry() {
    if (!bindingUsable) {
      AppLogger().unityEntry(
        'scene entry skipped disposed=$_disposed bindingAvailable=$_bindingAvailable readFailed=$_readFailed',
      );
      return null;
    }
    final generation = ++_sceneEntryGeneration;
    final lease = _sessionLifecycle?.activeLease;
    final visit = _currentVisit?.call();
    final progress = _captureProgressPublishGuard();
    if (_disposed ||
        (_sessionLifecycle != null && lease == null) ||
        (_currentVisit != null && visit == null) ||
        progress == null) {
      AppLogger().unityEntry(
        'scene entry skipped disposed=$_disposed '
        'sessionMissing=${_sessionLifecycle != null && lease == null} '
        'visitMissing=${_currentVisit != null && visit == null} '
        'progressUnavailable=${progress == null}',
      );
      return null;
    }
    return _SceneEntryGuard(generation, lease, visit, progress);
  }

  bool _sceneCurrent(_SceneEntryGuard guard) =>
      bindingUsable &&
      guard.generation == _sceneEntryGeneration &&
      (guard.lease == null || guard.lease!.isCurrent) &&
      (_currentVisit == null || _currentVisit() == guard.visit);

  /// Invalidates all account-scoped progress publishing continuations.
  ///
  /// The account lifecycle invalidates its [SessionLease] independently. This
  /// epoch also covers an in-flight Unity visit that must stop publishing
  /// before its next asynchronous continuation.
  void invalidateUserProgressPublishing({required String reason}) {
    _progressPublishEpoch += 1;
    _sceneEntryGeneration += 1;
    AppLogger().info(
      '[StorySync] invalidate progress publishing reason=$reason '
      'visit=$_unityVisitCount epoch=$_progressPublishEpoch',
    );
  }

  /// These callbacks do not consult the lifetime of this data service.
  StoryStartupOperations get startupOperations => StoryStartupOperations(
    initialize: _initUnityEngine,
    pause: _pauseResonancePlayback,
    show: _showUnity,
  );

  /// Attach menu bookkeeping to the current data binding after startup was accepted.
  StoryEntryResult acceptStartedMenu() {
    final scene = _beginSceneEntry();
    if (scene == null || !_sceneCurrent(scene)) {
      return const StoryEntryResult.cancelled();
    }
    _activeSession = null;
    _storyControlActive = true;
    onUnitySurfaceShown();
    return const StoryEntryResult.accepted();
  }

  /// Record the requested scene without dispatching its data. The current
  /// host protocol cannot establish presented/bridge-ready evidence; a later
  /// entry phase will perform guarded bootstrap after those facts are known.
  StoryEntryResult acceptStartedScene({
    required String characterId,
    required String sceneId,
    String? storyId,
    int? unityStoryId,
    List<String> permissions = const [],
  }) {
    final scene = _beginSceneEntry();
    if (scene == null || !_sceneCurrent(scene)) {
      return const StoryEntryResult.cancelled();
    }
    _activeSession = _StorySession(
      characterId: characterId,
      storyId: storyId,
      unityStoryId: unityStoryId,
    );
    _storyControlActive = true;
    onUnitySurfaceShown();
    return const StoryEntryResult.accepted();
  }

  Future<void> prepareEngine() => _initUnityEngine();

  /// Show Unity's story main page (hero Live2D + chapter menu) without
  /// entering a specific story. Unity handles story selection internally.
  Future<StoryEntryResult> showStoryMenu() async {
    if (!_enableLegacyTestTransport && bindingUsable) {
      return StoryEntryResult.failed(StateError('Use the Story entry coordinator'), StackTrace.current);
    }
    final scene = _beginSceneEntry();
    if (scene == null) return const StoryEntryResult.cancelled();
    try {
      await _initUnityEngine();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] initUnityEngine failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_sceneCurrent(scene)) {
        return StoryEntryResult.failed(
          StateError('Unity 引擎初始化失败：$error'),
          stackTrace,
        );
      }
      return const StoryEntryResult.cancelled();
    }

    if (!_sceneCurrent(scene)) return const StoryEntryResult.cancelled();

    try {
      await _pauseResonancePlayback?.call();
    } catch (error) {
      AppLogger().warning(
        '[Story] pause resonance playback failed before entering Unity: $error',
      );
    }

    if (!_sceneCurrent(scene)) return const StoryEntryResult.cancelled();

    // No active session — the user picks a story from Unity's menu.
    _activeSession = null;
    _storyControlActive = true;

    try {
      await _showUnity();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] showUnity failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_sceneCurrent(scene)) {
        _storyControlActive = false;
        return StoryEntryResult.failed(
          StateError('打开 Unity 视图失败：$error'),
          stackTrace,
        );
      }
      return const StoryEntryResult.cancelled();
    }
    if (!_sceneCurrent(scene)) return const StoryEntryResult.cancelled();
    onUnitySurfaceShown();
    return const StoryEntryResult.accepted();
  }

  Future<StoryEntryResult> enterScene({
    required String characterId,
    required String sceneId,
    String? storyId,
    int? unityStoryId,
    List<String> permissions = const [],
  }) async {
    if (!_enableLegacyTestTransport && bindingUsable) {
      return StoryEntryResult.failed(StateError('Use the Story scene coordinator'), StackTrace.current);
    }
    final scene = _beginSceneEntry();
    if (scene == null) return const StoryEntryResult.cancelled();
    final scenePermissions = List<String>.unmodifiable(permissions);
    // Unity 相关调用都捕获异常并向上抛统一信息，避免 MethodChannel 未实现、
    // Unity 场景加载失败等底层错误直接让 APP 闪退。
    try {
      await _initUnityEngine();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] initUnityEngine failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_sceneCurrent(scene)) {
        return StoryEntryResult.failed(
          StateError('Unity 引擎初始化失败：$error'),
          stackTrace,
        );
      }
      return const StoryEntryResult.cancelled();
    }

    if (!_sceneCurrent(scene)) return const StoryEntryResult.cancelled();

    try {
      await _pauseResonancePlayback?.call();
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] pause resonance playback failed before entering Unity: $error',
      );
      AppLogger().debug(
        '[Story] pause resonance playback stackTrace: $stackTrace',
      );
    }

    if (!_sceneCurrent(scene)) return const StoryEntryResult.cancelled();

    _activeSession = _StorySession(
      characterId: characterId,
      storyId: storyId,
      unityStoryId: unityStoryId,
    );
    _storyControlActive = true;

    try {
      await _showUnity();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] showUnity failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_sceneCurrent(scene)) {
        _activeSession = null;
        _storyControlActive = false;
        return StoryEntryResult.failed(
          StateError('打开 Unity 视图失败：$error'),
          stackTrace,
        );
      }
      return const StoryEntryResult.cancelled();
    }

    if (!_sceneCurrent(scene)) return const StoryEntryResult.cancelled();

    onUnitySurfaceShown();

    if (storyId != null) {
      await _syncStoryProgressBeforeEnter(storyId, scene: scene);
    }

    if (!_sceneCurrent(scene)) return const StoryEntryResult.cancelled();

    await _sendEnterSceneBootstrap(
      characterId: characterId,
      sceneId: sceneId,
      storyId: storyId,
      unityStoryId: unityStoryId,
      permissions: scenePermissions,
      scene: scene,
    );
    if (!_sceneCurrent(scene)) return const StoryEntryResult.cancelled();
    return const StoryEntryResult.accepted();
  }

  /// Ends the Flutter-side story session exactly once.
  ///
  /// The app-lifetime lease coordinator owns device and host cleanup.
  Future<void> exitScene({
    bool notifyUnity = true,
    bool releaseStoryControl = true,
    bool Function()? canFinishExit,
  }) {
    if (notifyUnity && !_enableLegacyTestTransport) {
      return Future<void>.error(StateError('Use the identity-bound Story host terminal'));
    }
    if (canFinishExit != null && !canFinishExit()) return Future.value();
    if (!notifyUnity && releaseStoryControl && !_storyControlActive) {
      AppLogger().warning(
        '[BT-Sync] exitScene ignored: no active story control '
        'service=$instanceId visit=$_unityVisitCount notifyUnity=$notifyUnity '
        'hasActiveSession=${_activeSession != null}',
      );
      return Future.value();
    }
    final inFlight = _exitInFlight;
    if (inFlight != null) return inFlight;
    _sceneEntryGeneration++;

    late final Future<void> exit;
    exit = _exitScene(
      notifyUnity: notifyUnity,
      canFinishExit: canFinishExit,
    ).whenComplete(() {
      if (identical(_exitInFlight, exit)) {
        _exitInFlight = null;
      }
    });
    _exitInFlight = exit;
    return exit;
  }

  Future<void> _exitScene({
    required bool notifyUnity,
    bool Function()? canFinishExit,
  }) async {
    if (canFinishExit != null && !canFinishExit()) return;
    AppLogger().info(
      '[BT-Sync] exitScene service=$instanceId visit=$_unityVisitCount '
      'notifyUnity=$notifyUnity '
      'ts=${DateTime.now().toIso8601String()}',
    );
    _activeSession = null;
    _storyControlActive = false;
    _lastAnimationState = null;
    AppLogger().info(
      '[Story] exitScene completed '
      'visit=$_unityVisitCount ts=${DateTime.now().toIso8601String()}',
    );

    if (!notifyUnity) {
      // `requestExit` is sent after Android has already returned Flutter to
      // the foreground, so Flutter overlays may be shown again now.
      if (canFinishExit == null || canFinishExit()) {
        _onUnitySurfaceVisibilityChanged?.call(false);
      }
      return;
    }

    try {
      await _sendToUnity(
        const UnityMessage(type: FlutterToUnityMessages.exitScene),
      );
    } finally {
      if (canFinishExit == null || canFinishExit()) {
        await _showFlutter();
        // Keep Unity marked visible if the native surface switch itself fails.
        if (canFinishExit == null || canFinishExit()) {
          _onUnitySurfaceVisibilityChanged?.call(false);
        }
      }
    }
  }

  Future<void> skipToCheckpoint(String checkpointId) {
    return _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.skipToCheckpoint,
        data: {'checkpointId': checkpointId},
      ),
    );
  }

  Future<void> syncUserProgress({String? storyId}) async {
    if (!_enableLegacyTestTransport) {
      throw StateError('Use the identity-bound Story progress dispatcher');
    }
    final targetStoryId = storyId ?? _activeSession?.storyId;
    if (targetStoryId == null) return;

    final guard = _captureProgressPublishGuard();
    if (guard == null) return;
    final checkpoints = await _readCheckpoints(targetStoryId);
    if (!_isProgressPublishGuardCurrent(guard)) return;
    await _sendUserProgressPayload(
      storyId: targetStoryId,
      checkpoints: checkpoints,
      guard: guard,
    );
  }

  /// 菜单/章节列表：向 Unity 推送解锁进度（配置表就绪或章节 UI 打开时调用）。
  ///
  /// [storyId] 为空时遍历 [StoryCatalog.entries]；有活跃剧情会话时仅推当前章。
  Future<void> publishMenuUserProgressToUnity({String? storyId}) async {
    final guard = _captureProgressPublishGuard();
    if (guard == null) return;
    final sessionStoryId = _activeSession?.storyId;
    final catalogProgress = _onCatalogProgress;
    if (catalogProgress != null) {
      final targets = <StoryCatalogProgressTarget>[];
      if (sessionStoryId != null && sessionStoryId.isNotEmpty) {
        targets.add((storyId: sessionStoryId, characterId: _activeSession?.characterId ?? '',
          unityStoryId: _activeSession?.unityStoryId));
      } else if (storyId != null && storyId.isNotEmpty) {
        final matched = _resolveCatalogEntry(rawStoryId: storyId);
        targets.add((storyId: matched?.storyId ?? storyId, characterId: matched?.characterId ?? '',
          unityStoryId: matched?.unityStoryId));
      } else {
        targets.addAll(StoryCatalog.entries.map((entry) => (storyId: entry.storyId,
          characterId: entry.characterId, unityStoryId: entry.unityStoryId)));
      }
      if (!await catalogProgress(List.unmodifiable(targets))) throw StateError('Story catalog relay failed');
      return;
    }
    if (!_enableLegacyTestTransport) {
      throw StateError('Story catalog dispatcher is unavailable');
    }
    if (sessionStoryId != null && sessionStoryId.isNotEmpty) {
      await _publishStoryProgressToUnity(
        storyId: sessionStoryId,
        unityStoryId: _activeSession?.unityStoryId,
        characterId: _activeSession?.characterId,
        guard: guard,
      );
      return;
    }

    if (storyId != null && storyId.isNotEmpty) {
      final matched = _resolveCatalogEntry(rawStoryId: storyId);
      await _publishStoryProgressToUnity(
        storyId: matched?.storyId ?? storyId,
        unityStoryId: matched?.unityStoryId,
        characterId: matched?.characterId,
        guard: guard,
      );
      return;
    }

    for (final entry in StoryCatalog.entries) {
      if (!_isProgressPublishGuardCurrent(guard)) return;
      await _publishStoryProgressToUnity(
        storyId: entry.storyId,
        unityStoryId: entry.unityStoryId,
        characterId: entry.characterId,
        guard: guard,
      );
    }
  }

  Future<void> _publishStoryProgressToUnity({
    required String storyId,
    int? unityStoryId,
    String? characterId,
    required _ProgressPublishGuard guard,
  }) async {
    try {
      await _storyRepository.syncStoryProgressFromServer(storyId);
      if (!_isProgressPublishGuardCurrent(guard)) return;
      _invalidateStoryCheckpoints(storyId);
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] sync progress before userProgress failed for '
        '$storyId: $error',
      );
      AppLogger().debug('[Story] userProgress sync stackTrace: $stackTrace');
    }
    if (!_isProgressPublishGuardCurrent(guard)) return;

    final checkpoints = await _readCheckpoints(storyId);
    if (!_isProgressPublishGuardCurrent(guard)) return;
    await _sendUserProgressPayload(
      storyId: storyId,
      unityStoryId: unityStoryId,
      characterId: characterId,
      checkpoints: checkpoints,
      guard: guard,
    );
  }

  Future<void> _sendEnterSceneBootstrap({
    required String characterId,
    required String sceneId,
    required String? storyId,
    int? unityStoryId,
    required List<String> permissions,
    required _SceneEntryGuard scene,
  }) async {
    if (storyId == null) return;

    final checkpoints = await _readCheckpoints(storyId);
    if (!_sceneCurrent(scene)) return;
    _logCheckpointPayload(
      reason: 'enterScene',
      storyId: storyId,
      checkpoints: checkpoints,
    );
    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.enterScene,
        data: {
          'characterId': characterId,
          'sceneId': sceneId,
          'storyId': storyId,
          if (unityStoryId != null) 'unityStoryId': unityStoryId,
          'permissions': permissions,
          'checkpoints': _buildUnityCheckpoints(
            storyId: storyId,
            characterId: characterId,
            checkpoints: checkpoints,
          ),
        },
      ),
    );
    await _sendUserProgressPayload(
      storyId: storyId,
      unityStoryId: unityStoryId,
      checkpoints: checkpoints,
      guard: scene.progress,
      characterId: characterId,
      scene: scene,
    );
  }

  Future<void> _syncStoryProgressBeforeEnter(
    String storyId, {
    _SceneEntryGuard? scene,
    _ProgressPublishGuard? guard,
  }) async {
    try {
      final checkpoints = await _storyRepository.syncStoryProgressFromServer(
        storyId,
      );
      if (scene != null && !_sceneCurrent(scene)) return;
      if (guard != null && !_isProgressPublishGuardCurrent(guard)) return;
      _logCheckpointPayload(
        reason: 'preEnterSync',
        storyId: storyId,
        checkpoints: checkpoints,
      );
      _invalidateStoryCheckpoints(storyId);
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] pre-enter story progress sync failed: storyId=$storyId '
        'error=$error',
      );
      AppLogger().debug('[Story] pre-enter sync stackTrace: $stackTrace');
    }
  }

  Future<void> _sendUserProgressPayload({
    required String storyId,
    int? unityStoryId,
    String? characterId,
    required List<StoryCheckpoint> checkpoints,
    _ProgressPublishGuard? guard,
    _SceneEntryGuard? scene,
    int? expectedSceneRevision,
  }) async {
    final effectiveGuard = guard ?? _captureProgressPublishGuard();
    if ((scene != null && !_sceneCurrent(scene)) ||
        (expectedSceneRevision != null && _sessionState.sceneRevision != expectedSceneRevision) ||
        effectiveGuard == null ||
        !_isProgressPublishGuardCurrent(effectiveGuard)) {
      return;
    }
    final effectiveUnityStoryId =
        scene == null
            ? unityStoryId ?? _activeSession?.unityStoryId
            : unityStoryId;
    final effectiveCharacterId =
        characterId ?? _activeSession?.characterId ?? '';
    final completedSections =
        checkpoints
            .where((checkpoint) => checkpoint.isUnlocked)
            .map((checkpoint) => checkpoint.sectionId)
            .where((sectionId) => sectionId.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    final unityCheckpoints = _buildUnityCheckpoints(
      storyId: storyId,
      characterId: effectiveCharacterId,
      checkpoints: checkpoints,
    );
    final payload = {
      'storyId': storyId,
      'storyCode': storyId,
      if (effectiveUnityStoryId != null) 'unityStoryId': effectiveUnityStoryId,
      'completedSections': completedSections,
      'checkpoints': unityCheckpoints,
    };

    AppLogger().info(
      '[Story] send userProgress storyId=$storyId '
      'unityStoryId=$effectiveUnityStoryId '
      'checkpoints=${unityCheckpoints.length} '
      'completedSections=${completedSections.length}',
    );

    await _sendToUnity(
      UnityMessage(type: FlutterToUnityMessages.userProgress, data: payload),
    );
    if (!_isProgressPublishGuardCurrent(effectiveGuard) ||
        (expectedSceneRevision != null && _sessionState.sceneRevision != expectedSceneRevision) ||
        (scene != null && !_sceneCurrent(scene))) {
      return;
    }
    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.restoreUnlockProgress,
        data: {
          'storyId': storyId,
          if (effectiveUnityStoryId != null)
            'unityStoryId': effectiveUnityStoryId,
          'payloadJson': jsonEncode({
            'storyId': storyId,
            'storyCode': storyId,
            if (effectiveUnityStoryId != null)
              'unityStoryId': effectiveUnityStoryId,
            'completedSections': completedSections,
            'checkpoints': unityCheckpoints,
          }),
        },
      ),
    );
  }

  List<Map<String, dynamic>> _buildUnityCheckpoints({
    required String storyId,
    required String characterId,
    required List<StoryCheckpoint> checkpoints,
  }) {
    return List<Map<String, dynamic>>.generate(checkpoints.length, (index) {
      final checkpoint = checkpoints[index];
      final parsedCheckpointId = int.tryParse(checkpoint.checkpointId);
      final order = index + 1;
      final checkpointName =
          checkpoint.sectionId.isNotEmpty
              ? checkpoint.sectionId
              : checkpoint.checkpointId;
      return {
        'checkpointCode': checkpoint.checkpointId,
        'checkpointId': parsedCheckpointId,
        'checkpointName': checkpointName,
        'checkpointOrder': order,
        'description': '',
        'isEnd': checkpoint.isEnding ? 1 : 0,
        'isStart': index == 0 ? 1 : 0,
        'roleCode': characterId,
        'status': checkpoint.isUnlocked ? 1 : 0,
        'storyCode': storyId,
        'userIsFinished': checkpoint.isUnlocked ? '1' : '0',
      };
    }, growable: false);
  }

  Future<bool> handleUnityMessage(UnityMessage message) async {
    if (message.type == UnityToFlutterMessages.enterSceneAck) {
      return true;
    }
    try {
      var handled = true;
      switch (message.type) {
        case UnityToFlutterMessages.unityReady:
          break;
        case UnityToFlutterMessages.configReady:
          handled = await _handleConfigReady();
          break;
        case UnityToFlutterMessages.requestUserProgress:
          final storyCode = _readString(message.data, const [
            'storyCode',
            'storyId',
          ]);
          await publishMenuUserProgressToUnity(storyId: storyCode);
          break;
        case UnityToFlutterMessages.sectionComplete:
          await _handleSectionComplete(message.data);
          break;
        case UnityToFlutterMessages.checkpointReached:
          await _handleCheckpointReached(message.data);
          break;
        case UnityToFlutterMessages.checkpointProgress:
          await _handleCheckpointProgress(message.data);
          break;
        case UnityToFlutterMessages.animationState:
          _lastAnimationState = _readString(message.data, const ['state']);
          break;
        case UnityToFlutterMessages.requestExit:
          await exitScene(notifyUnity: false);
          break;
        case UnityToFlutterMessages.storyComplete:
          await _handleStoryComplete(message.data);
          break;
        case UnityToFlutterMessages.storyEntered:
          await _handleStoryEntered(message.data);
          break;
        case UnityToFlutterMessages.requestNextStory:
          await _handleRequestNextStory(message.data);
          break;
      }
      return handled;
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] handleUnityMessage FAILED type=${message.type}',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  Future<bool> _handleConfigReady() async {
    final visit = _unityVisitCount;
    if (_configProgressPublishedVisit == visit) {
      AppLogger().info('[Story] ignore duplicate configReady visit=$visit');
      return true;
    }
    if (_configProgressSyncingVisit == visit &&
        _configProgressSyncInFlight != null) {
      return _configProgressSyncInFlight!;
    }
    final sync = () async {
      try {
        await publishMenuUserProgressToUnity();
        _configProgressPublishedVisit = visit;
        return true;
      } catch (error, stackTrace) {
        AppLogger().warning('[Story] configReady progress sync failed: $error');
        AppLogger().debug('[Story] configReady stackTrace: $stackTrace');
        return false;
      }
    }();
    _configProgressSyncingVisit = visit;
    _configProgressSyncInFlight = sync;
    try {
      return await sync;
    } finally {
      if (_configProgressSyncingVisit == visit) {
        _configProgressSyncingVisit = null;
        _configProgressSyncInFlight = null;
      }
    }
  }

  /// Unity entered a story (from its own menu). Create a Flutter-side session
  /// so that requestNextStory / sectionComplete / storyComplete work.
  /// Also sync progress from server → send restoreUnlockProgress to Unity.
  Future<void> _handleStoryEntered(Map<String, dynamic> data) async {
    final guard = _captureProgressPublishGuard();
    if (guard == null) return;
    final rawStoryId = _readString(data, const ['storyId']);
    final unityStoryId = _readInt(data, const ['unityStoryId']);
    if (rawStoryId == null && unityStoryId == null) return;

    final matched = _resolveCatalogEntry(
      rawStoryId: rawStoryId,
      unityStoryId: unityStoryId,
    );
    final resolvedStoryId = matched?.storyId ?? rawStoryId;
    final resolvedUnityStoryId = matched?.unityStoryId ?? unityStoryId;

    _activeSession = _StorySession(
      characterId: matched?.characterId ?? '',
      storyId: resolvedStoryId,
      unityStoryId: resolvedUnityStoryId,
    );
    final sceneRevision = _sessionState.sceneRevision;
    AppLogger().info(
      '[Story] session created from Unity storyEntered: '
      'rawStoryId=$rawStoryId resolvedStoryId=$resolvedStoryId '
      'unityStoryId=$resolvedUnityStoryId',
    );

    // Sync checkpoint progress from server and send to Unity so it can
    // restore UnlockManager state (CurMarkPointIndex, AddMarkPoint).
    // Without this, entering from Unity's menu skips the restoreUnlockProgress
    // that normally happens via enterScene.
    if (resolvedStoryId != null) {
      try {
        final catalogProgress = _onCatalogProgress;
        if (catalogProgress != null) {
          await catalogProgress([(storyId: resolvedStoryId, characterId: matched?.characterId ?? '',
            unityStoryId: resolvedUnityStoryId)]);
          return;
        }
        if (!_enableLegacyTestTransport) return;
        await _syncStoryProgressBeforeEnter(resolvedStoryId, guard: guard);
        if (!_isProgressPublishGuardCurrent(guard) || _sessionState.sceneRevision != sceneRevision) return;
        final checkpoints = await _readCheckpoints(resolvedStoryId);
        if (!_isProgressPublishGuardCurrent(guard) || _sessionState.sceneRevision != sceneRevision) return;
        await _sendUserProgressPayload(
          storyId: resolvedStoryId,
          unityStoryId: resolvedUnityStoryId,
          checkpoints: checkpoints,
          guard: guard,
          expectedSceneRevision: sceneRevision,
        );
        AppLogger().info(
          '[Story] storyEntered: synced progress to Unity '
          'checkpoints=${checkpoints.length}',
        );
      } catch (error) {
        AppLogger().warning(
          '[Story] storyEntered: progress sync failed: $error',
        );
      }
    }
  }

  Future<void> _handleSectionComplete(Map<String, dynamic> data) async {
    final session = _activeSession;
    if (session == null || session.storyId == null) {
      AppLogger().warning(
        'Ignoring sectionComplete because no active story session exists.',
      );
      return;
    }

    final sectionId = _readString(data, const ['sectionId']);
    if (sectionId == null || sectionId.isEmpty) return;

    await _storyRepository.saveProgress(
      StoryProgress(
        characterId: session.characterId,
        storyId: session.storyId!,
        currentSectionId: sectionId,
      ),
    );
    _invalidateStoryProgress(session.characterId, session.storyId!);
  }

  Future<void> _handleCheckpointReached(Map<String, dynamic> data) async {
    final account = _sessionLifecycle?.activeLease;
    final visit = _currentVisit?.call();
    if (!bindingUsable || (_sessionLifecycle != null && account == null) ||
        (_currentVisit != null && visit == null)) return;
    final session = _activeSession;
    final storyId = _readString(data, const ['storyId']) ?? session?.storyId;
    final checkpointId = _readString(data, const ['checkpointId']);

    if (storyId == null || checkpointId == null || checkpointId.isEmpty) {
      return;
    }
    final needsProgress = session != null && session.storyId == storyId;
    if (needsProgress && _onCheckpointProgress == null && !_enableLegacyTestTransport) {
      AppLogger().warning('[Story] checkpoint update rejected: scoped progress dispatcher unavailable');
      return;
    }
    final checkpointRequest = needsProgress && _onCheckpointProgress != null
        ? _onCheckpointProgress!((storyId: storyId, characterId: session!.characterId,
            unityStoryId: session!.unityStoryId)) : null;
    if (needsProgress && _onCheckpointProgress != null && checkpointRequest == null) return;
    bool current() => (account == null || account.isCurrent) &&
        (_currentVisit == null || _currentVisit() == visit);

    final sectionId =
        _readString(data, const ['sectionId']) ??
        session?.lastCompletedSectionId ??
        '';
    final isEnding = _readBool(data, const ['isEnding']) ?? false;

    await _storyRepository.saveCheckpoint(
      StoryCheckpoint(
        storyId: storyId,
        checkpointId: checkpointId,
        sectionId: sectionId,
        isEnding: isEnding,
        isUnlocked: true,
      ),
    );
    if (!current()) return;
    if (!bindingUsable) {
      if (checkpointRequest != null) await _publishCheckpointProgress(checkpointRequest);
      return;
    }
    _invalidateStoryCheckpoints(storyId);

    if (session != null && session.storyId == storyId) {
      if (identical(session, _activeSession)) session.lastCompletedSectionId = sectionId.isEmpty ? null : sectionId;
      await _uploadCheckpointProgress(
        storyId: storyId,
        checkpointId: checkpointId,
        checkpointOrder: _readInt(data, const ['checkpointOrder']),
        roleCode: session.characterId,
        isCurrent: () => current() && bindingUsable,
      );
      if (!current()) return;
      if (checkpointRequest != null) { await _publishCheckpointProgress(checkpointRequest); }
      else { await syncUserProgress(storyId: storyId); }
    }
  }

  Future<void> _handleCheckpointProgress(Map<String, dynamic> data) async {
    final account = _sessionLifecycle?.activeLease;
    final visit = _currentVisit?.call();
    if (!bindingUsable || (_sessionLifecycle != null && account == null) ||
        (_currentVisit != null && visit == null)) return;
    final session = _activeSession;
    var storyId = _resolveStoryId(data);
    final checkpointId = _readString(data, const [
      'checkpointCode',
      'checkpointId',
    ]);

    if (storyId == null || checkpointId == null || checkpointId.isEmpty) {
      AppLogger().warning('[Story] ignore checkpointProgress: $data');
      return;
    }
    final needsProgress = session != null && session.storyId == storyId;
    if (needsProgress && _onCheckpointProgress == null && !_enableLegacyTestTransport) {
      AppLogger().warning('[Story] checkpoint update rejected: scoped progress dispatcher unavailable');
      return;
    }
    final checkpointRequest = needsProgress && _onCheckpointProgress != null
        ? _onCheckpointProgress!((storyId: storyId, characterId: session!.characterId,
            unityStoryId: session!.unityStoryId)) : null;
    if (needsProgress && _onCheckpointProgress != null && checkpointRequest == null) return;
    bool current() => (account == null || account.isCurrent) &&
        (_currentVisit == null || _currentVisit() == visit);

    await _storyRepository.saveCheckpoint(
      StoryCheckpoint(
        storyId: storyId,
        checkpointId: checkpointId,
        sectionId: checkpointId,
        isUnlocked: true,
      ),
    );
    if (!current()) return;
    if (!bindingUsable) {
      if (checkpointRequest != null) await _publishCheckpointProgress(checkpointRequest);
      return;
    }
    _invalidateStoryCheckpoints(storyId);

    await _uploadCheckpointProgress(
      storyId: storyId,
      checkpointId: checkpointId,
      checkpointOrder: _readInt(data, const ['checkpointOrder']),
      roleCode:
          _readString(data, const ['roleCode', 'characterId']) ??
          session?.characterId,
      isCurrent: () => current() && bindingUsable,
    );

    if (session != null && session.storyId == storyId) {
      if (!current()) return;
      if (checkpointRequest != null) { await _publishCheckpointProgress(checkpointRequest); }
      else { await syncUserProgress(storyId: storyId); }
    }
  }

  Future<void> _publishCheckpointProgress(StoryCheckpointProgressRequest request) async {
    if (!request.isCurrent()) return;
    if (!await request.publish()) {
      AppLogger().warning('[Story] checkpoint progress unconfirmed: relay incomplete');
    }
  }

  Future<void> _uploadCheckpointProgress({
    required String storyId,
    required String checkpointId,
    int? checkpointOrder,
    String? roleCode,
    bool Function()? isCurrent,
  }) async {
    try {
      if (isCurrent != null && !isCurrent()) return;
      await _storyRepository.uploadCheckpointProgress(
        storyId: storyId,
        checkpointId: checkpointId,
        checkpointOrder: checkpointOrder,
        roleCode: roleCode,
      );
      if (isCurrent != null && !isCurrent()) return;
      await _storyRepository.syncStoryProgressFromServer(storyId);
      if (isCurrent != null && !isCurrent()) return;
      _invalidateStoryCheckpoints(storyId);
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] upload checkpoint progress failed: '
        'storyId=$storyId checkpointId=$checkpointId error=$error',
      );
      AppLogger().debug(
        '[Story] upload checkpoint progress stackTrace: $stackTrace',
      );
    }
  }

  Future<void> _handleStoryComplete(Map<String, dynamic> data) async {
    final session = _activeSession;
    if (session == null || session.storyId == null) {
      AppLogger().warning(
        'Ignoring storyComplete because no active story session exists.',
      );
      return;
    }

    final storyId = _readString(data, const ['storyId']) ?? session.storyId!;
    if (storyId != session.storyId) return;

    final currentProgress = await _storyRepository.getProgress(
      session.characterId,
      storyId,
    );

    await _storyRepository.saveProgress(
      StoryProgress(
        characterId: session.characterId,
        storyId: storyId,
        currentSectionId:
            currentProgress?.currentSectionId ?? session.lastCompletedSectionId,
        isCompleted: true,
      ),
    );
    _invalidateStoryProgress(session.characterId, storyId);
  }

  Future<void> _handleRequestNextStory(Map<String, dynamic> data) async {
    AppLogger().info('[Story] requestNextStory received data=$data');

    final session = _activeSession;
    // Prefer session storyId, fallback to storyId in message data
    final currentStoryId =
        session?.storyId ?? _readString(data, const ['storyId']);
    if (currentStoryId == null) {
      AppLogger().warning(
        '[Story] requestNextStory: no storyId found, ignoring',
      );
      return;
    }

    const entries = StoryCatalog.entries;
    // Use unified catalog resolution — handles Unity int storyId, string storyId,
    // and session.unityStoryId fallback in one place.
    final unityId =
        session?.unityStoryId ?? _readInt(data, const ['unityStoryId']);
    final currentEntry = _resolveCatalogEntry(
      rawStoryId: currentStoryId,
      unityStoryId: unityId,
    );
    final idx =
        currentEntry != null
            ? entries.indexWhere((e) => e.storyId == currentEntry.storyId)
            : -1;
    if (idx < 0 || idx >= entries.length - 1) {
      AppLogger().warning(
        '[Story] requestNextStory: no next story '
        'currentStoryId=$currentStoryId idx=$idx total=${entries.length}, ignoring',
      );
      // Don't exitScene — Unity will handle the UI (e.g., show finish screen).
      return;
    }

    final next = entries[idx + 1];
    if (_onNextStoryScene == null && !_enableLegacyTestTransport) {
      throw StateError('Story scene dispatcher is unavailable');
    }
    final scene = _beginSceneEntry();
    if (scene == null) return;
    _onNextStoryAccepted?.call();
    if (!_sceneCurrent(scene)) return;
    AppLogger().info(
      '[Story] requestNextStory: transitioning '
      '$currentStoryId → ${next.storyId} (unityId=${next.unityStoryId})',
    );

    _lastAnimationState = null;

    _activeSession = _StorySession(
      characterId: next.characterId,
      storyId: next.storyId,
      unityStoryId: next.unityStoryId,
    );

    final sceneHandler = _onNextStoryScene;
    if (sceneHandler != null) {
      // Production uses the stable scene owner; it accepts synchronously and
      // captures this target before any data or platform work can await.
      sceneHandler(next);
      return;
    }
    await _syncStoryProgressBeforeEnter(next.storyId, scene: scene);
    if (!_sceneCurrent(scene)) return;

    AppLogger().info('[Story] requestNextStory: sending enterScene');
    await _sendEnterSceneBootstrap(
      characterId: next.characterId,
      sceneId: next.sceneId,
      storyId: next.storyId,
      unityStoryId: next.unityStoryId,
      permissions: [next.permission],
      scene: scene,
    );
    AppLogger().info('[Story] requestNextStory: enterScene sent');
  }

  String? _readString(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value is String && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  int? _readInt(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value is int) return value;
      if (value is double) return value.round();
      if (value is String) return int.tryParse(value);
    }
    return null;
  }

  /// Resolve a storyId that may be a Unity int string (e.g. "1") or a Flutter
  /// catalog string (e.g. "ch01_v0_stage_sec01") into a [StoryCatalogEntry].
  /// Tries [unityStoryId] (int) first, then [rawStoryId] (string) against
  /// both [StoryCatalogEntry.unityStoryId] and [StoryCatalogEntry.storyId].
  static StoryCatalogEntry? _resolveCatalogEntry({
    String? rawStoryId,
    int? unityStoryId,
  }) {
    for (final e in StoryCatalog.entries) {
      if (unityStoryId != null && e.unityStoryId == unityStoryId) return e;
    }
    if (rawStoryId != null) {
      for (final e in StoryCatalog.entries) {
        if (e.storyId == rawStoryId) return e;
      }
      // rawStoryId might be a Unity int string like "1"
      final parsed = int.tryParse(rawStoryId);
      if (parsed != null) {
        for (final e in StoryCatalog.entries) {
          if (e.unityStoryId == parsed) return e;
        }
      }
    }
    return null;
  }

  /// Resolve a storyId from Unity message data into a Flutter catalog storyId.
  /// Returns the canonical catalog storyId, or the raw value as fallback.
  String? _resolveStoryId(Map<String, dynamic> data) {
    final raw = _readString(data, const ['storyCode', 'storyId']);
    final unityId = _readInt(data, const ['unityStoryId']);
    // Also check session for unityStoryId
    final effectiveUnityId = unityId ?? _activeSession?.unityStoryId;
    final entry = _resolveCatalogEntry(
      rawStoryId: raw,
      unityStoryId: effectiveUnityId,
    );
    if (entry != null) return entry.storyId;
    // If session already has a resolved storyId and raw matches Unity int, use session
    final session = _activeSession;
    if (raw != null &&
        session?.storyId != null &&
        session?.unityStoryId != null) {
      if (raw == session!.unityStoryId.toString()) return session.storyId;
    }
    return raw;
  }

  bool? _readBool(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value is bool) return value;
      if (value is String) {
        switch (value.toLowerCase()) {
          case 'true':
          case '1':
            return true;
          case 'false':
          case '0':
            return false;
        }
      }
      if (value is num) return value != 0;
    }
    return null;
  }

  void _logCheckpointPayload({
    required String reason,
    required String storyId,
    required List<StoryCheckpoint> checkpoints,
  }) {
    final unlocked =
        checkpoints.where((checkpoint) => checkpoint.isUnlocked).length;
    AppLogger().info(
      '[Story] $reason storyId=$storyId '
      'checkpoints=${checkpoints.length} unlocked=$unlocked',
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final observer in List.of(_bindingObservers)) {
      observer(null, null);
    }
    _bindingObservers.clear();
    _sceneEntryGeneration++;
    unawaited(_unitySubscription?.cancel() ?? Future<void>.value());
  }

  _ProgressPublishGuard? _captureProgressPublishGuard() {
    if (!bindingUsable) return null;
    final lifecycle = _sessionLifecycle;
    if (lifecycle == null) {
      return _ProgressPublishGuard(epoch: _progressPublishEpoch);
    }
    final lease = lifecycle.activeLease;
    if (lease == null) {
      AppLogger().warning(
        '[StorySync] skip user progress publish: no active account session',
      );
      return null;
    }
    return _ProgressPublishGuard(epoch: _progressPublishEpoch, lease: lease);
  }

  bool _isProgressPublishGuardCurrent(_ProgressPublishGuard guard) {
    return bindingUsable &&
        guard.epoch == _progressPublishEpoch &&
        (guard.lease == null || guard.lease!.isCurrent);
  }
}

/// Context owned by the app lifetime rather than an account data binding.
final class StoryBridgeSessionState {
  _StorySession? _activeSession;
  int _unityVisitCount = 0;
  int _sceneRevision = 0;
  int get sceneRevision => _sceneRevision;
  /// Records Unity's current scene without reading or mutating account data.
  void rememberUnityStory(Map<String, dynamic> data) {
    final raw = data['storyId'];
    final rawStoryId = raw is String && raw.isNotEmpty ? raw : null;
    final unityRaw = data['unityStoryId'];
    final unityId = unityRaw is int ? unityRaw
        : unityRaw is double ? unityRaw.round()
        : unityRaw is String ? int.tryParse(unityRaw) : null;
    if (rawStoryId == null && unityId == null) return;
    final entry = StoryBridgeService._resolveCatalogEntry(rawStoryId: rawStoryId, unityStoryId: unityId);
    _activeSession = _StorySession(characterId: entry?.characterId ?? '',
      storyId: entry?.storyId ?? rawStoryId, unityStoryId: entry?.unityStoryId ?? unityId);
    _sceneRevision++;
  }
  void clear() {
    _activeSession = null;
    _unityVisitCount = 0;
    _sceneRevision++;
  }
}

final class _SceneEntryGuard {
  const _SceneEntryGuard(
    this.generation,
    this.lease,
    this.visit,
    this.progress,
  );
  final int generation;
  final SessionLease? lease;
  final Object? visit;
  final _ProgressPublishGuard progress;
}

class _ProgressPublishGuard {
  const _ProgressPublishGuard({required this.epoch, this.lease});

  final int epoch;
  final SessionLease? lease;
}

class _StorySession {
  _StorySession({
    required this.characterId,
    required this.storyId,
    this.unityStoryId,
  });

  final String characterId;
  final String? storyId;
  final int? unityStoryId;
  String? lastCompletedSectionId;
}
