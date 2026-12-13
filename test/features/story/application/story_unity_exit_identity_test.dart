import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/story_unity_device_bridge.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_unity_sync_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/unity');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  Future<void> sendExit(int token) async {
    await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(MethodCall(
      'onUnityIngress', {'json': jsonEncode(const UnityMessage(type: UnityToFlutterMessages.requestExit).toJson()),
        'evidence': {'ingressSequence': 1, 'hostVisitToken': token, 'gateGeneration': 1,
          'allowedAtIngress': false, 'closedSyncGeneration': 1, 'relayedRevision': null}})), (_) {});
    await Future<void>.delayed(Duration.zero);
  }

  test('story.exit.ingress.old-host-cannot-release-current-visit', () async {
    final unity = UnityBridge();
    final session = SessionLifecycle()..beginSession('user');
    final leases = StoryControlLeaseCoordinator(sessionLifecycle: session,
      enterStoryControl: () {}, exitStoryControl: () {});
    var notices = 0;
    final sync = StoryUnitySyncCoordinator(unityBridge: unity, storyBridgeService: null,
      storyControlLeaseCoordinator: leases, sessionLifecycle: session,
      pendingBuffer: StoryUnityPendingMessageBuffer(), requireExitEvidence: true,
      hostVisitToken: () => 8, onVisitExit: (_) => notices++);
    final lease = await leases.acquire();
    await sendExit(7);
    expect(leases.currentLease?.token, lease!.token);
    expect(notices, 0);
    await sendExit(8);
    expect(leases.currentLease, isNull);
    expect(notices, 1);
    await sync.dispose(); await leases.dispose(); unity.dispose(); session.dispose();
  });

  test('story.exit.ingress.missing-evidence-cannot-release-current-visit', () async {
    final unity = UnityBridge();
    final session = SessionLifecycle()..beginSession('user');
    final leases = StoryControlLeaseCoordinator(sessionLifecycle: session,
      enterStoryControl: () {}, exitStoryControl: () {});
    var notices = 0;
    final sync = StoryUnitySyncCoordinator(unityBridge: unity, storyBridgeService: null,
      storyControlLeaseCoordinator: leases, sessionLifecycle: session,
      pendingBuffer: StoryUnityPendingMessageBuffer(), requireExitEvidence: true,
      hostVisitToken: () => 8, onVisitExit: (_) => notices++);
    final lease = (await leases.acquire())!;
    final json = jsonEncode(const UnityMessage(type: UnityToFlutterMessages.requestExit).toJson());
    await messenger.handlePlatformMessage(channel.name,
      channel.codec.encodeMethodCall(MethodCall('onUnityMessage', json)), (_) {});
    await Future<void>.delayed(Duration.zero);
    expect(leases.currentLease?.token, lease.token);
    expect(notices, 0);
    await leases.release(lease.token, reason: 'test-cleanup');
    await sync.dispose(); await leases.dispose(); unity.dispose(); session.dispose();
  });

  test('story.exit.late-callback.cannot-pop-after-new-visit-retires', () async {
    final unity = UnityBridge();
    final session = SessionLifecycle()..beginSession('user');
    late StoryControlLeaseCoordinator leases;
    var released = 0;
    leases = StoryControlLeaseCoordinator(sessionLifecycle: session, enterStoryControl: () {},
      exitStoryControl: () {
        if (++released == 1) {
          unawaited(leases.acquire().then<void>((lease) async {
            if (lease != null) await leases.release(lease.token, reason: 'new-visit-end');
          }));
        }
      });
    var notices = 0;
    final sync = StoryUnitySyncCoordinator(unityBridge: unity, storyBridgeService: null,
      storyControlLeaseCoordinator: leases, sessionLifecycle: session,
      pendingBuffer: StoryUnityPendingMessageBuffer(), requireExitEvidence: true,
      hostVisitToken: () => 8, onVisitExit: (_) => notices++);
    await leases.acquire();
    await sendExit(8);
    await Future<void>.delayed(Duration.zero);
    expect(leases.currentLease, isNull);
    expect(released, 2);
    expect(notices, 0);
    await sync.dispose(); await leases.dispose(); unity.dispose(); session.dispose();
  });

  test('story.exit.late-callback.cannot-pop-after-account-switch', () async {
    final unity = UnityBridge();
    final session = SessionLifecycle()..beginSession('first');
    final leases = StoryControlLeaseCoordinator(sessionLifecycle: session, enterStoryControl: () {},
      exitStoryControl: () {
        final termination = session.beginTermination(SessionTerminationReason.accountSwitch);
        session.completeTermination(termination);
        session.beginSession('second');
      });
    var notices = 0;
    final sync = StoryUnitySyncCoordinator(unityBridge: unity, storyBridgeService: null,
      storyControlLeaseCoordinator: leases, sessionLifecycle: session,
      pendingBuffer: StoryUnityPendingMessageBuffer(), requireExitEvidence: true,
      hostVisitToken: () => 8, onVisitExit: (_) => notices++);
    await leases.acquire();
    await sendExit(8);
    expect(notices, 0);
    expect(session.snapshot.isActive, isTrue);
    await sync.dispose(); await leases.dispose(); unity.dispose(); session.dispose();
  });

  test('story.runtime-loss.late-callback.cannot-pop-new-visit', () async {
    final unity = UnityBridge();
    final session = SessionLifecycle()..beginSession('user');
    late StoryControlLeaseCoordinator leases;
    var releases = 0;
    leases = StoryControlLeaseCoordinator(sessionLifecycle: session, enterStoryControl: () {},
      exitStoryControl: () {
        if (++releases == 1) {
          unawaited(leases.acquire().then<void>((next) async {
            if (next != null) await leases.release(next.token, reason: 'new-visit-end');
          }));
        }
      });
    final notifications = <int>[];
    final sync = StoryUnitySyncCoordinator(unityBridge: unity, storyBridgeService: null,
      storyControlLeaseCoordinator: leases, sessionLifecycle: session,
      pendingBuffer: StoryUnityPendingMessageBuffer(), onVisitExit: (lease) => notifications.add(lease.token));
    final original = (await leases.acquire())!;
    sync.handleRuntimeLost(UnityDeviceVisit(sessionGeneration: original.sessionGeneration, token: original.token));
    await Future<void>.delayed(Duration.zero);
    expect(releases, 2);
    expect(leases.currentLease, isNull);
    expect(notifications, isEmpty);
    await sync.dispose(); await leases.dispose(); unity.dispose(); session.dispose();
  });
}
