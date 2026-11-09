import 'dart:async';
import 'dart:convert';

import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/models/device_signal.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../domain/models/story_catalog.dart';
import '../../domain/models/story_checkpoint.dart';
import '../../domain/models/story_progress.dart';
import '../../domain/repositories/story_repository.dart';

class StoryBridgeService {
  StoryBridgeService({
    required Stream<UnityMessage> unityMessages,
    required Future<void> Function(UnityMessage message) sendToUnity,
    required Future<void> Function() showUnity,
    required Future<void> Function() showFlutter,
    required Future<void> Function() initUnityEngine,
    required StoryRepository storyRepository,
    required BleSignalArbitrator signalArbitrator,
    void Function()? prepareStoryOutput,
    void Function(BleOutputLease lease, DeviceSignal signal)? submitStoryOutput,
    Future<void> Function()? pauseResonancePlayback,
    Future<void> Function()? enterStoryControl,
    FutureOr<void> Function()? exitStoryControl,
    required void Function(String characterId, String storyId)
    invalidateStoryProgress,
    required void Function(String storyId) invalidateStoryCheckpoints,
    Future<void> Function()? onAfterUnityShown,
    void Function(bool visible)? onUnitySurfaceVisibilityChanged,
    SessionLifecycle? sessionLifecycle,
    bool listenToUnityMessages = true,
  }) : _sendToUnity = sendToUnity,
       _showUnity = showUnity,
       _showFlutter = showFlutter,
       _initUnityEngine = initUnityEngine,
       _storyRepository = storyRepository,
       _signalArbitrator = signalArbitrator,
       _prepareStoryOutput = prepareStoryOutput,
       _submitStoryOutput = submitStoryOutput,
       _pauseResonancePlayback = pauseResonancePlayback,
       _enterStoryControl = enterStoryControl,
       _exitStoryControl = exitStoryControl,
       _invalidateStoryProgress = invalidateStoryProgress,
       _invalidateStoryCheckpoints = invalidateStoryCheckpoints,
       _onAfterUnityShown = onAfterUnityShown,
       _onUnitySurfaceVisibilityChanged = onUnitySurfaceVisibilityChanged,
       _sessionLifecycle = sessionLifecycle,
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
  final BleSignalArbitrator _signalArbitrator;
  final void Function()? _prepareStoryOutput;
  final void Function(BleOutputLease lease, DeviceSignal signal)?
  _submitStoryOutput;
  BleOutputLease? _outputLease;
  final Future<void> Function()? _pauseResonancePlayback;
  final Future<void> Function()? _enterStoryControl;
  final FutureOr<void> Function()? _exitStoryControl;
  final void Function(String characterId, String storyId)
  _invalidateStoryProgress;
  final void Function(String storyId) _invalidateStoryCheckpoints;
  final Future<void> Function()? _onAfterUnityShown;
  final void Function(bool visible)? _onUnitySurfaceVisibilityChanged;
  final SessionLifecycle? _sessionLifecycle;

  static var _nextInstanceId = 0;

  /// Identifies this provider-owned instance in lifecycle diagnostics.
  final int instanceId;

  StreamSubscription<UnityMessage>? _unitySubscription;

  _StorySession? _activeSession;
  Future<void>? _exitInFlight;
  bool _storyControlActive = false;
  bool _bluetoothEnabled = true;
  String? _lastAnimationState;
  bool? _lastBluetoothConnected;
  String? _lastBluetoothDeviceModel;

  bool get bluetoothEnabled => _bluetoothEnabled;
  String? get lastAnimationState => _lastAnimationState;
  int get unityVisitCount => _unityVisitCount;

  void bindOutputLease(BleOutputLease? lease) {
    _outputLease = lease;
  }

  /// 每次 Flutter 侧显示 Unity 容器时递增，便于区分同一次测试中的第几次进入。
  void onUnitySurfaceShown() {
    _unityVisitCount += 1;
    AppLogger().info(
      '[BT-Sync] onUnitySurfaceShown visit=$_unityVisitCount '
      'bluetoothEnabled=$_bluetoothEnabled '
      'cachedConnected=$_lastBluetoothConnected '
      'hasActiveSession=${_activeSession != null} '
      'ts=${DateTime.now().toIso8601String()}',
    );
  }

  /// Resets Flutter-side forwarding state before each Unity session.
  void resetBluetoothForwardingForUnity() {
    _bluetoothEnabled = true;
    AppLogger().info(
      '[BT-Sync] resetBluetoothForwardingForUnity visit=$_unityVisitCount '
      'ts=${DateTime.now().toIso8601String()}',
    );
  }

  /// Ensures the signal sender can run after reconnecting BLE.
  void prepareSignalSenderForUnity() {
    final prepare = _prepareStoryOutput;
    if (prepare != null) {
      prepare();
      return;
    }
    _signalArbitrator.prepareForStorySession();
  }

  int _unityVisitCount = 0;
  int? _configProgressPublishedVisit;
  int? _configProgressSyncingVisit;
  Future<bool>? _configProgressSyncInFlight;
  int _progressPublishEpoch = 0;

  /// Invalidates all account-scoped progress publishing continuations.
  ///
  /// The account lifecycle invalidates its [SessionLease] independently. This
  /// epoch also covers an in-flight Unity visit that must stop publishing
  /// before its next asynchronous continuation.
  void invalidateUserProgressPublishing({required String reason}) {
    _progressPublishEpoch += 1;
    AppLogger().info(
      '[StorySync] invalidate progress publishing reason=$reason '
      'visit=$_unityVisitCount epoch=$_progressPublishEpoch',
    );
  }

  Future<void> prepareEngine() => _initUnityEngine();

  /// Show Unity's story main page (hero Live2D + chapter menu) without
  /// entering a specific story. Unity handles story selection internally.
  Future<void> showStoryMenu() async {
    try {
      await _initUnityEngine();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] initUnityEngine failed',
        error: error,
        stackTrace: stackTrace,
      );
      throw StateError('Unity 引擎初始化失败：$error');
    }

    try {
      await _pauseResonancePlayback?.call();
    } catch (error) {
      AppLogger().warning(
        '[Story] pause resonance playback failed before entering Unity: $error',
      );
    }

    // No active session — the user picks a story from Unity's menu.
    _activeSession = null;
    await _enterStoryControl?.call();
    _storyControlActive = true;

    try {
      await _showUnity();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] showUnity failed',
        error: error,
        stackTrace: stackTrace,
      );
      _storyControlActive = false;
      _exitStoryControl?.call();
      throw StateError('打开 Unity 视图失败：$error');
    }
  }

  Future<void> enterScene({
    required String characterId,
    required String sceneId,
    String? storyId,
    int? unityStoryId,
    List<String> permissions = const [],
  }) async {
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
      throw StateError('Unity 引擎初始化失败：$error');
    }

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

    _activeSession = _StorySession(
      characterId: characterId,
      storyId: storyId,
      unityStoryId: unityStoryId,
    );
    await _enterStoryControl?.call();
    _storyControlActive = true;

    try {
      await _showUnity();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] showUnity failed',
        error: error,
        stackTrace: stackTrace,
      );
      _activeSession = null;
      _storyControlActive = false;
      _exitStoryControl?.call();
      throw StateError('打开 Unity 视图失败：$error');
    }

    if (storyId != null) {
      await _syncStoryProgressBeforeEnter(storyId);
    }

    await _sendEnterSceneBootstrap(
      characterId: characterId,
      sceneId: sceneId,
      storyId: storyId,
      unityStoryId: unityStoryId,
      permissions: permissions,
    );
  }

  /// Ends the Flutter-side story session exactly once.
  ///
  /// A Unity-originated [requestExit] has already switched the native surface
  /// back to Flutter. The BLE hand-off must therefore complete before, and
  /// independently from, any optional native UI call. Otherwise a missing or
  /// failed MethodChannel call can leave the Story output lease active after
  /// the user is visibly back in Flutter.
  Future<void> exitScene({
    bool notifyUnity = true,
    bool releaseStoryControl = true,
  }) {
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

    late final Future<void> exit;
    exit = _exitScene(
      notifyUnity: notifyUnity,
      releaseStoryControl: releaseStoryControl,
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
    required bool releaseStoryControl,
  }) async {
    AppLogger().info(
      '[BT-Sync] exitScene service=$instanceId visit=$_unityVisitCount '
      'notifyUnity=$notifyUnity '
      'bluetoothEnabledBefore=$_bluetoothEnabled '
      'ts=${DateTime.now().toIso8601String()}',
    );
    _activeSession = null;
    _storyControlActive = false;
    _lastAnimationState = null;
    _bluetoothEnabled = true;
    if (releaseStoryControl) await _exitStoryControl?.call();
    AppLogger().info(
      '[BT-Sync] exitScene reset bluetoothEnabled=true '
      'visit=$_unityVisitCount ts=${DateTime.now().toIso8601String()}',
    );

    if (!notifyUnity) {
      // `requestExit` is sent after Android has already returned Flutter to
      // the foreground, so Flutter overlays may be shown again now.
      _onUnitySurfaceVisibilityChanged?.call(false);
      return;
    }

    try {
      await _sendToUnity(
        const UnityMessage(type: FlutterToUnityMessages.exitScene),
      );
    } finally {
      await _showFlutter();
      // Keep Unity marked visible if the native surface switch itself fails.
      _onUnitySurfaceVisibilityChanged?.call(false);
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
    final targetStoryId = storyId ?? _activeSession?.storyId;
    if (targetStoryId == null) return;

    final guard = _captureProgressPublishGuard();
    if (guard == null) return;
    final checkpoints = await _storyRepository.getCheckpoints(targetStoryId);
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
      _invalidateStoryCheckpoints(storyId);
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] sync progress before userProgress failed for '
        '$storyId: $error',
      );
      AppLogger().debug('[Story] userProgress sync stackTrace: $stackTrace');
    }
    if (!_isProgressPublishGuardCurrent(guard)) return;

    final checkpoints = await _storyRepository.getCheckpoints(storyId);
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
  }) async {
    if (storyId == null) return;

    final checkpoints = await _storyRepository.getCheckpoints(storyId);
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
      guard: _captureProgressPublishGuard(),
    );
    await _sendCachedBluetoothState();
  }

  Future<void> _syncStoryProgressBeforeEnter(String storyId) async {
    try {
      final checkpoints = await _storyRepository.syncStoryProgressFromServer(
        storyId,
      );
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

  Future<void> syncBluetoothState({
    required bool connected,
    String? deviceModel,
  }) {
    AppLogger().info(
      '[BT-Sync] syncBluetoothState send connected=$connected '
      'deviceModel=$deviceModel cached=$_lastBluetoothConnected '
      'ts=${DateTime.now().toIso8601String()}',
    );
    _lastBluetoothConnected = connected;
    _lastBluetoothDeviceModel = deviceModel;
    return _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.bluetoothState,
        data: {'connected': connected, 'deviceModel': deviceModel},
      ),
    );
  }

  /// Pushes cached [bluetoothState] + [bluetoothToggle] to Unity (e.g. after
  /// Unity is visible or sends [unityReady]).
  Future<void> publishBluetoothUiStateToUnity() => _sendCachedBluetoothState();

  Future<void> setBluetoothEnabled(bool enabled) async {
    _bluetoothEnabled = enabled;

    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.bluetoothToggle,
        data: {'enabled': enabled},
      ),
    );

    if (!enabled) {
      _submitIdleOutput(reason: 'flutter-bluetooth-toggle-off');
    }
  }

  Future<void> _sendUserProgressPayload({
    required String storyId,
    int? unityStoryId,
    String? characterId,
    required List<StoryCheckpoint> checkpoints,
    _ProgressPublishGuard? guard,
  }) async {
    final effectiveGuard = guard ?? _captureProgressPublishGuard();
    if (effectiveGuard == null ||
        !_isProgressPublishGuardCurrent(effectiveGuard)) {
      return;
    }
    final effectiveUnityStoryId = unityStoryId ?? _activeSession?.unityStoryId;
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
    if (!_isProgressPublishGuardCurrent(effectiveGuard)) return;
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

  Future<void> _sendCachedBluetoothState() async {
    final connected = _lastBluetoothConnected ?? false;
    AppLogger().info(
      '[BT-Sync] _sendCachedBluetoothState connected=$connected '
      'deviceModel=$_lastBluetoothDeviceModel enabled=$_bluetoothEnabled '
      'ts=${DateTime.now().toIso8601String()}',
    );
    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.bluetoothState,
        data: {
          'connected': connected,
          'deviceModel': _lastBluetoothDeviceModel,
        },
      ),
    );

    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.bluetoothToggle,
        data: {'enabled': _bluetoothEnabled},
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
    if (message.type == UnityToFlutterMessages.bluetoothSignal ||
        message.type == UnityToFlutterMessages.bluetoothSignalEnded ||
        message.type == UnityToFlutterMessages.bluetoothToggle) {
      AppLogger().info(
        '[BT-Sync] handleUnityMessage dispatch type=${message.type} '
        'visit=$_unityVisitCount bluetoothEnabled=$_bluetoothEnabled '
        'hasActiveSession=${_activeSession != null} '
        'arbitratorSource=${_signalArbitrator.activeSource?.name} '
        'ts=${DateTime.now().toIso8601String()}',
      );
    }
    try {
      var handled = true;
      switch (message.type) {
        case UnityToFlutterMessages.bluetoothSignal:
          _handleBluetoothSignal(message.data);
          break;
        case UnityToFlutterMessages.bluetoothToggle:
          await _handleBluetoothToggle(message.data);
          break;
        case UnityToFlutterMessages.unityReady:
          AppLogger().info(
            '[Story] Unity ready visit=$_unityVisitCount '
            'bluetoothEnabled=$_bluetoothEnabled '
            'hasActiveSession=${_activeSession != null}',
          );
          await _onAfterUnityShown?.call();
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
        case UnityToFlutterMessages.bluetoothSignalEnded:
          AppLogger().info(
            '[BT-Sync] bluetoothSignalEnded release story source '
            'ts=${DateTime.now().toIso8601String()}',
          );
          _submitIdleOutput(reason: 'unity-signal-ended');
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
        await _syncStoryProgressBeforeEnter(resolvedStoryId);
        final checkpoints = await _storyRepository.getCheckpoints(
          resolvedStoryId,
        );
        await _sendUserProgressPayload(
          storyId: resolvedStoryId,
          unityStoryId: resolvedUnityStoryId,
          checkpoints: checkpoints,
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

    try {
      await _onAfterUnityShown?.call();
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] sync bluetooth UI after storyEntered failed: $error',
      );
      AppLogger().debug(
        '[Story] storyEntered bluetooth stackTrace: $stackTrace',
      );
    }
  }

  Future<void> _handleBluetoothToggle(Map<String, dynamic> data) async {
    final enabled = _readBool(data, const ['enabled']) ?? true;
    AppLogger().info(
      '[BT-Sync] _handleBluetoothToggle visit=$_unityVisitCount '
      'enabled=$enabled was=$_bluetoothEnabled '
      'ts=${DateTime.now().toIso8601String()}',
    );
    _bluetoothEnabled = enabled;
    if (!enabled) {
      _submitIdleOutput(reason: 'unity-bluetooth-toggle-off');
    } else {
      prepareSignalSenderForUnity();
    }
  }

  void _handleBluetoothSignal(Map<String, dynamic> data) {
    final swing = _readInt(data, const ['swing']) ?? 0;
    final vibration = _readInt(data, const ['vibration']) ?? 0;
    final durationMs = _readInt(data, const ['durationMs', 'signalDurationMs']);
    final delayMs = _readInt(data, const ['delayMs', 'signalDelayMs']);
    final isActiveSignal = swing > 0 || vibration > 0;

    // Unity may send bluetoothToggle(false) from timeline StopEvent while local
    // BlueEnable stays true and PlayBlue still fires. Forward active signals
    // whenever Unity emits them; rely on Unity to stop emitting when the user
    // disables Bluetooth in-game.
    if (isActiveSignal && !_bluetoothEnabled) {
      AppLogger().info(
        '[BT-Sync] _handleBluetoothSignal re-enable forwarding visit=$_unityVisitCount '
        'swing=$swing vibration=$vibration '
        'ts=${DateTime.now().toIso8601String()}',
      );
      _bluetoothEnabled = true;
    }

    if (!isActiveSignal && !_bluetoothEnabled) {
      AppLogger().info(
        '[BT-Sync] _handleBluetoothSignal DROPPED idle visit=$_unityVisitCount '
        'bluetoothEnabled=false data=$data '
        'ts=${DateTime.now().toIso8601String()}',
      );
      return;
    }

    AppLogger().info(
      '[BT-Sync] _handleBluetoothSignal ACCEPT visit=$_unityVisitCount '
      'swing=$swing vibration=$vibration durationMs=$durationMs delayMs=$delayMs '
      'ts=${DateTime.now().toIso8601String()}',
    );

    final lease = _outputLease;
    if (lease == null) {
      AppLogger().warning(
        '[BT-Sync] _handleBluetoothSignal dropped: no Story output lease '
        'visit=$_unityVisitCount swing=$swing vibration=$vibration',
      );
      return;
    }
    _submitStorySignal(
      lease,
      DeviceSignal(
        levels: {
          DeviceSignalOutput.swing: swing.clamp(0, 100),
          DeviceSignalOutput.vibration: vibration.clamp(0, 100),
        },
        durationMs: durationMs,
        delayMs: delayMs,
      ),
    );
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
    final session = _activeSession;
    final storyId = _readString(data, const ['storyId']) ?? session?.storyId;
    final checkpointId = _readString(data, const ['checkpointId']);

    if (storyId == null || checkpointId == null || checkpointId.isEmpty) {
      return;
    }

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
    _invalidateStoryCheckpoints(storyId);

    if (session != null && session.storyId == storyId) {
      session.lastCompletedSectionId = sectionId.isEmpty ? null : sectionId;
      await _uploadCheckpointProgress(
        storyId: storyId,
        checkpointId: checkpointId,
        checkpointOrder: _readInt(data, const ['checkpointOrder']),
        roleCode: session.characterId,
      );
      await syncUserProgress(storyId: storyId);
    }
  }

  Future<void> _handleCheckpointProgress(Map<String, dynamic> data) async {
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

    await _storyRepository.saveCheckpoint(
      StoryCheckpoint(
        storyId: storyId,
        checkpointId: checkpointId,
        sectionId: checkpointId,
        isUnlocked: true,
      ),
    );
    _invalidateStoryCheckpoints(storyId);

    await _uploadCheckpointProgress(
      storyId: storyId,
      checkpointId: checkpointId,
      checkpointOrder: _readInt(data, const ['checkpointOrder']),
      roleCode:
          _readString(data, const ['roleCode', 'characterId']) ??
          session?.characterId,
    );

    if (session != null && session.storyId == storyId) {
      await syncUserProgress(storyId: storyId);
    }
  }

  Future<void> _uploadCheckpointProgress({
    required String storyId,
    required String checkpointId,
    int? checkpointOrder,
    String? roleCode,
  }) async {
    try {
      await _storyRepository.uploadCheckpointProgress(
        storyId: storyId,
        checkpointId: checkpointId,
        checkpointOrder: checkpointOrder,
        roleCode: roleCode,
      );
      await _storyRepository.syncStoryProgressFromServer(storyId);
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
    AppLogger().info(
      '[Story] requestNextStory: transitioning '
      '$currentStoryId → ${next.storyId} (unityId=${next.unityStoryId})',
    );

    _submitIdleOutput(reason: 'next-story');
    _lastAnimationState = null;
    _bluetoothEnabled = true;

    _activeSession = _StorySession(
      characterId: next.characterId,
      storyId: next.storyId,
      unityStoryId: next.unityStoryId,
    );

    await _syncStoryProgressBeforeEnter(next.storyId);

    AppLogger().info('[Story] requestNextStory: sending enterScene');
    await _sendEnterSceneBootstrap(
      characterId: next.characterId,
      sceneId: next.sceneId,
      storyId: next.storyId,
      unityStoryId: next.unityStoryId,
      permissions: [next.permission],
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
    unawaited(_unitySubscription?.cancel() ?? Future<void>.value());
    _submitIdleOutput(reason: 'bridge-dispose');
  }

  void _submitIdleOutput({required String reason}) {
    final lease = _outputLease;
    if (lease == null) return;
    AppLogger().info(
      '[BT-Sync] submit Story idle output reason=$reason '
      'visit=$_unityVisitCount',
    );
    _submitStorySignal(lease, DeviceSignal(levels: const {}));
  }

  void _submitStorySignal(BleOutputLease lease, DeviceSignal signal) {
    final submit = _submitStoryOutput;
    if (submit != null) {
      submit(lease, signal);
      return;
    }
    _signalArbitrator.submit(
      lease,
      signal,
      logicalDeviceId: lease.logicalDeviceId,
    );
  }

  _ProgressPublishGuard? _captureProgressPublishGuard() {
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
    return guard.epoch == _progressPublishEpoch &&
        (guard.lease == null || guard.lease!.isCurrent);
  }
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
