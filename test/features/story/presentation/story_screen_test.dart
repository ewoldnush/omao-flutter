import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';
import 'package:omao_app/features/device/application/providers/device_history_providers.dart';
import 'package:omao_app/features/story/application/providers/story_providers.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_unity_sync_coordinator.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';
import 'package:omao_app/features/story/presentation/screens/story_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'story.screen.direct-route-runs-remote-verification-and-device-history-gates',
    (tester) async {
      final unityBridge = _FakeUnityBridge();
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator(
        BleSignalSender(manager, BleDeviceProtocol()),
        manager,
      );
      var showStoryMenuCalls = 0;
      var deviceHistoryReads = 0;
      final auth = _VerifiedAuthNotifier();
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final controlLeaseCoordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: lifecycle,
        enterStoryControl: () async {},
        exitStoryControl: () {},
      );
      final service = StoryBridgeService(
        unityMessages: unityBridge.messages,
        sendToUnity: (_) async {},
        showUnity: () async => showStoryMenuCalls += 1,
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
        signalArbitrator: arbitrator,
        enterStoryControl: () async {},
        exitStoryControl: () {},
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
      );
      final router = GoRouter(
        initialLocation: '/story',
        routes: [
          GoRoute(path: '/story', builder: (_, _) => const StoryScreen()),
        ],
      );
      addTearDown(() async {
        router.dispose();
        service.dispose();
        await controlLeaseCoordinator.dispose();
        lifecycle.dispose();
        unityBridge.dispose();
        arbitrator.dispose();
        manager.dispose();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            unityBridgeProvider.overrideWithValue(unityBridge),
            storyBridgeServiceProvider.overrideWithValue(service),
            sessionLifecycleProvider.overrideWithValue(lifecycle),
            storyControlLeaseCoordinatorProvider.overrideWithValue(
              controlLeaseCoordinator,
            ),
            authNotifierProvider.overrideWith(() => auth),
            hasEverConnectedDeviceProvider.overrideWith((_) async {
              deviceHistoryReads += 1;
              return true;
            }),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(auth.refreshCalls, 1);
      expect(deviceHistoryReads, 1);
      expect(showStoryMenuCalls, 1);
    },
  );

  testWidgets('story.control.entry.failure-releases-acquired-lease', (
    tester,
  ) async {
    final unityBridge = _FakeUnityBridge();
    final manager = _FakeBleConnectionManager();
    final arbitrator = BleSignalArbitrator(
      BleSignalSender(manager, BleDeviceProtocol()),
      manager,
    );
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var exitCalls = 0;
    var showFlutterCalls = 0;
    final controlLeaseCoordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () async {},
      exitStoryControl: () => exitCalls++,
    );
    final service = StoryBridgeService(
      unityMessages: unityBridge.messages,
      sendToUnity: (_) async {},
      showUnity: () async => throw StateError('show failed'),
      showFlutter: () async => showFlutterCalls++,
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      signalArbitrator: arbitrator,
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final router = GoRouter(
      initialLocation: '/story',
      routes: [GoRoute(path: '/story', builder: (_, _) => const StoryScreen())],
    );
    addTearDown(() async {
      router.dispose();
      await controlLeaseCoordinator.dispose();
      lifecycle.dispose();
      service.dispose();
      unityBridge.dispose();
      arbitrator.dispose();
      manager.dispose();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          unityBridgeProvider.overrideWithValue(unityBridge),
          storyBridgeServiceProvider.overrideWithValue(service),
          storyControlLeaseCoordinatorProvider.overrideWithValue(
            controlLeaseCoordinator,
          ),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
          hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(controlLeaseCoordinator.currentLease, isNull);
    expect(exitCalls, 1);
    expect(showFlutterCalls, 1);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('story.control.entry.init-failure-releases-acquired-lease', (
    tester,
  ) async {
    final unityBridge = _FakeUnityBridge();
    final manager = _FakeBleConnectionManager();
    final arbitrator = BleSignalArbitrator(
      BleSignalSender(manager, BleDeviceProtocol()),
      manager,
    );
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var exitCalls = 0;
    var showUnityCalls = 0;
    var showFlutterCalls = 0;
    final controlLeaseCoordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () async {},
      exitStoryControl: () => exitCalls++,
    );
    final service = StoryBridgeService(
      unityMessages: unityBridge.messages,
      sendToUnity: (_) async {},
      showUnity: () async => showUnityCalls++,
      showFlutter: () async => showFlutterCalls++,
      initUnityEngine: () async => throw StateError('init failed'),
      storyRepository: _FakeStoryRepository(),
      signalArbitrator: arbitrator,
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final router = GoRouter(
      initialLocation: '/story',
      routes: [GoRoute(path: '/story', builder: (_, _) => const StoryScreen())],
    );
    addTearDown(() async {
      router.dispose();
      await controlLeaseCoordinator.dispose();
      lifecycle.dispose();
      service.dispose();
      unityBridge.dispose();
      arbitrator.dispose();
      manager.dispose();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          unityBridgeProvider.overrideWithValue(unityBridge),
          storyBridgeServiceProvider.overrideWithValue(service),
          storyControlLeaseCoordinatorProvider.overrideWithValue(
            controlLeaseCoordinator,
          ),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
          hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(controlLeaseCoordinator.currentLease, isNull);
    expect(exitCalls, 1);
    expect(showUnityCalls, 0);
    expect(showFlutterCalls, 1);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('story.control.exit-paths.release-durable-lease', (tester) async {
    final unityBridge = _FakeUnityBridge();
    final manager = _FakeBleConnectionManager();
    final arbitrator = BleSignalArbitrator(
      BleSignalSender(manager, BleDeviceProtocol()),
      manager,
    );
    var exitCalls = 0;
    final sentMessages = <UnityMessage>[];
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    late ProviderContainer container;
    final service = StoryBridgeService(
      unityMessages: unityBridge.messages,
      sendToUnity: (message) async => sentMessages.add(message),
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      signalArbitrator: arbitrator,
      enterStoryControl: () async {},
      exitStoryControl: () => exitCalls += 1,
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final controlLeaseCoordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () async {},
      exitStoryControl: () => exitCalls += 1,
    );
    final coordinator = StoryUnitySyncCoordinator(
      unityBridge: unityBridge,
      storyBridgeService: service,
      storyControlLeaseCoordinator: controlLeaseCoordinator,
      sessionLifecycle: lifecycle,
      pendingBuffer: StoryUnityPendingMessageBuffer(),
      onRequestExit: () {
        container.read(storyUnityExitRequestProvider.notifier).state++;
      },
    );
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder:
              (_, _) => Builder(
                builder:
                    (context) => Scaffold(
                      body: Center(
                        child: ElevatedButton(
                          onPressed: () => context.push('/story'),
                          child: const Text('open-story'),
                        ),
                      ),
                    ),
              ),
        ),
        GoRoute(path: '/story', builder: (_, _) => const StoryScreen()),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await coordinator.dispose();
      await controlLeaseCoordinator.dispose();
      lifecycle.dispose();
      service.dispose();
      unityBridge.dispose();
      arbitrator.dispose();
      manager.dispose();
      container.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container:
            container = ProviderContainer(
              overrides: [
                unityBridgeProvider.overrideWithValue(unityBridge),
                storyBridgeServiceProvider.overrideWithValue(service),
                storyUnitySyncCoordinatorProvider.overrideWithValue(
                  coordinator,
                ),
                storyControlLeaseCoordinatorProvider.overrideWithValue(
                  controlLeaseCoordinator,
                ),
                authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
                hasEverConnectedDeviceProvider.overrideWith((_) async => true),
              ],
            ),
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.tap(find.text('open-story'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(StoryScreen), findsOneWidget);

    unityBridge.emit(
      const UnityMessage(type: UnityToFlutterMessages.requestExit),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(StoryScreen), findsNothing);
    expect(exitCalls, 1);

    // Late traffic after disposal must not re-open or mutate the exited page.
    unityBridge.emit(
      const UnityMessage(type: UnityToFlutterMessages.requestExit),
    );
    await tester.pump();
    expect(find.byType(StoryScreen), findsNothing);
    // The global bridge ignores the duplicate once story control has already
    // been released; the disposed screen must not pop or send another exit.
    expect(exitCalls, 1);
    expect(sentMessages, isEmpty);

    await tester.tap(find.text('open-story'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(StoryScreen), findsOneWidget);

    router.pop();
    await tester.pump();
    await tester.pump();

    // Android may dispose the Flutter route while Unity is still visible.
    // The cached bridge must release the story session without reading ref
    // after ConsumerState disposal.
    expect(tester.takeException(), isNull);
    expect(exitCalls, 2);
    expect(sentMessages, [
      const UnityMessage(type: FlutterToUnityMessages.exitScene),
    ]);
  });

  testWidgets(
    'story.control.exit-race.flutter-route-and-unity-request-exit-is-idempotent',
    (tester) async {
      final unityBridge = _FakeUnityBridge();
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator(
        BleSignalSender(manager, BleDeviceProtocol()),
        manager,
      );
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      var exitCalls = 0;
      final sentMessages = <UnityMessage>[];
      late ProviderContainer container;
      final service = StoryBridgeService(
        unityMessages: unityBridge.messages,
        sendToUnity: (message) async => sentMessages.add(message),
        showUnity: () async {},
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
        signalArbitrator: arbitrator,
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        listenToUnityMessages: false,
      );
      final controlLeaseCoordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: lifecycle,
        enterStoryControl: () async {},
        exitStoryControl: () => exitCalls++,
      );
      final coordinator = StoryUnitySyncCoordinator(
        unityBridge: unityBridge,
        storyBridgeService: service,
        storyControlLeaseCoordinator: controlLeaseCoordinator,
        sessionLifecycle: lifecycle,
        pendingBuffer: StoryUnityPendingMessageBuffer(),
        onRequestExit: () {
          container.read(storyUnityExitRequestProvider.notifier).state++;
        },
      );
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder:
                (_, _) => Builder(
                  builder:
                      (context) => ElevatedButton(
                        onPressed: () => context.push('/story'),
                        child: const Text('open-story'),
                      ),
                ),
          ),
          GoRoute(path: '/story', builder: (_, _) => const StoryScreen()),
        ],
      );
      addTearDown(() async {
        router.dispose();
        await coordinator.dispose();
        await controlLeaseCoordinator.dispose();
        lifecycle.dispose();
        service.dispose();
        unityBridge.dispose();
        arbitrator.dispose();
        manager.dispose();
        container.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container:
              container = ProviderContainer(
                overrides: [
                  unityBridgeProvider.overrideWithValue(unityBridge),
                  storyBridgeServiceProvider.overrideWithValue(service),
                  storyUnitySyncCoordinatorProvider.overrideWithValue(
                    coordinator,
                  ),
                  storyControlLeaseCoordinatorProvider.overrideWithValue(
                    controlLeaseCoordinator,
                  ),
                  authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
                  hasEverConnectedDeviceProvider.overrideWith(
                    (_) async => true,
                  ),
                ],
              ),
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('open-story'));
      await tester.pump();
      await tester.pump();

      router.pop();
      unityBridge.emit(
        const UnityMessage(type: UnityToFlutterMessages.requestExit),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byType(StoryScreen), findsNothing);
      expect(controlLeaseCoordinator.currentLease, isNull);
      expect(exitCalls, 1);
      expect(sentMessages, hasLength(lessThanOrEqualTo(1)));
      expect(
        sentMessages.where(
          (message) => message.type == FlutterToUnityMessages.exitScene,
        ),
        hasLength(lessThanOrEqualTo(1)),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _FakeUnityBridge extends UnityBridge {
  final _messages = StreamController<UnityMessage>.broadcast();

  @override
  Stream<UnityMessage> get messages => _messages.stream;

  void emit(UnityMessage message) => _messages.add(message);

  @override
  void dispose() {
    _messages.close();
    super.dispose();
  }
}

class _VerifiedAuthNotifier extends AuthNotifier {
  int refreshCalls = 0;

  @override
  AsyncValue<User?> build() => const AsyncData(
    User(
      id: 'user-1',
      phone: '13800000000',
      isVerified: true,
      verificationStatus: VerificationStatus.verified,
    ),
  );

  @override
  Future<User?> refreshCurrentUser({
    bool preserveVerifiedOnStaleResponse = true,
  }) async {
    refreshCalls += 1;
    return state.valueOrNull;
  }
}

class _FakeBleConnectionManager extends BleConnectionManager {
  @override
  Stream<BleConnectionState> get connectionStateStream => const Stream.empty();

  @override
  bool get isConnected => true;
}

class _FakeStoryRepository implements StoryRepository {
  @override
  Future<void> cancelPendingCheckpointUploads() async {}

  @override
  Future<void> flushPendingCheckpointUploads() async {}

  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async =>
      const [];

  @override
  Future<StoryProgress?> getProgress(
    String characterId,
    String storyId,
  ) async => null;

  @override
  Future<void> pullAllStoryProgressFromServer() async {}

  @override
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint) async {}

  @override
  Future<void> saveProgress(StoryProgress progress) async {}

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async => const [];

  @override
  Future<void> unlockCheckpoint(String storyId, String checkpointId) async {}

  @override
  Future<void> uploadCheckpointProgress({
    required String storyId,
    required String checkpointId,
    int? checkpointOrder,
    String? roleCode,
  }) async {}
}
