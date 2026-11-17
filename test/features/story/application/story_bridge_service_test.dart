import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/platform/native_bridge.dart';
import 'package:omao_app/core/platform/page_switcher.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/device/application/control/device_feature_signal_output.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/story/domain/models/story_catalog.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const nativeChannel = MethodChannel('com.omao/native');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, null);
  });

  test('story.entry.interrupts-preset-before-first-story-signal', () async {
    final messages = StreamController<UnityMessage>();
    final manager = _FakeBleConnectionManager();
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    arbitrator.activateSessionOutput();
    final calls = <String>[];
    final service = StoryBridgeService(
      unityMessages: messages.stream,
      sendToUnity: (_) async {},
      initUnityEngine: () async => calls.add('init'),
      showUnity: () async => calls.add('show'),
      showFlutter: () async {},
      storyRepository: _FakeStoryRepository(),
      pauseResonancePlayback: () async => calls.add('pause-resonance'),
      enterStoryControl: () async => calls.add('enter-story-control'),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
    );
    addTearDown(() async {
      service.dispose();
      arbitrator.dispose();
      await messages.close();
      manager.dispose();
    });

    await service.showStoryMenu();

    expect(calls, ['init', 'pause-resonance', 'enter-story-control', 'show']);
  });

  test('story.exit.unity-request-releases-exclusive-control', () async {
    final messages = StreamController<UnityMessage>();
    final manager = _FakeBleConnectionManager();
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    arbitrator.activateSessionOutput();
    final calls = <String>[];
    final sentMessages = <UnityMessage>[];
    final service = StoryBridgeService(
      unityMessages: messages.stream,
      sendToUnity: (message) async => sentMessages.add(message),
      initUnityEngine: () async => calls.add('init'),
      showUnity: () async => calls.add('show-unity'),
      showFlutter: () async => calls.add('show-flutter'),
      storyRepository: _FakeStoryRepository(),
      enterStoryControl: () async {
        calls.add('enter-story-control');
        arbitrator.beginExclusiveControl(SignalSource.story);
      },
      exitStoryControl: () {
        calls.add('exit-story-control');
        arbitrator.endExclusiveControl(SignalSource.story);
        arbitrator.authorizeSource(null);
      },
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
    );
    addTearDown(() async {
      service.dispose();
      arbitrator.dispose();
      await messages.close();
      manager.dispose();
    });

    await service.showStoryMenu();
    expect(arbitrator.exclusiveSource, SignalSource.story);

    messages.add(const UnityMessage(type: UnityToFlutterMessages.requestExit));
    await _flushUnityMessage();

    expect(sentMessages, isEmpty);
    expect(calls, [
      'init',
      'enter-story-control',
      'show-unity',
      'exit-story-control',
    ]);
    expect(arbitrator.exclusiveSource, isNull);
    expect(arbitrator.authorizedSource, isNull);
  });

  test('story.exit.flutter-return-releases-exclusive-control', () async {
    final messages = StreamController<UnityMessage>();
    final manager = _FakeBleConnectionManager();
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    arbitrator.activateSessionOutput();
    final calls = <String>[];
    final sentMessages = <UnityMessage>[];
    final service = StoryBridgeService(
      unityMessages: messages.stream,
      sendToUnity: (message) async => sentMessages.add(message),
      initUnityEngine: () async => calls.add('init'),
      showUnity: () async => calls.add('show-unity'),
      showFlutter: () async => calls.add('show-flutter'),
      storyRepository: _FakeStoryRepository(),
      enterStoryControl: () async {
        calls.add('enter-story-control');
        arbitrator.beginExclusiveControl(SignalSource.story);
      },
      exitStoryControl: () {
        calls.add('exit-story-control');
        arbitrator.endExclusiveControl(SignalSource.story);
        arbitrator.authorizeSource(null);
      },
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
    );
    addTearDown(() async {
      service.dispose();
      arbitrator.dispose();
      await messages.close();
      manager.dispose();
    });

    await service.showStoryMenu();
    expect(arbitrator.exclusiveSource, SignalSource.story);

    await service.exitScene();

    expect(sentMessages, [
      const UnityMessage(type: FlutterToUnityMessages.exitScene),
    ]);
    expect(calls, [
      'init',
      'enter-story-control',
      'show-unity',
      'exit-story-control',
      'show-flutter',
    ]);
    expect(arbitrator.exclusiveSource, isNull);
    expect(arbitrator.authorizedSource, isNull);
  });

  test('story.exit.releases-control-when-flutter-switch-fails', () async {
    final harness = _StoryHarness(
      showFlutterError: StateError('channel failed'),
    );
    addTearDown(harness.dispose);

    await harness.service.showStoryMenu();
    expect(harness.arbitrator.exclusiveSource, SignalSource.story);

    await expectLater(harness.service.exitScene(), throwsStateError);

    expect(harness.calls, [
      'init',
      'pause-resonance',
      'enter-story-control',
      'show-unity',
      'exit-story-control',
      'show-flutter',
    ]);
    expect(harness.arbitrator.exclusiveSource, isNull);
    expect(harness.arbitrator.authorizedSource, isNull);
  });

  test('core.platform.native-bridge.show-hide.failure-degrades', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pageSwitcher = PageSwitcher(NativeBridge());

    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      if (call.method == 'switchToUnity') {
        throw PlatformException(code: 'show-failed');
      }
      return null;
    });
    final showFailure = _StoryHarness(showUnity: pageSwitcher.showUnity);
    addTearDown(showFailure.dispose);

    await expectLater(showFailure.service.showStoryMenu(), throwsStateError);
    expect(showFailure.calls, [
      'init',
      'pause-resonance',
      'enter-story-control',
      'show-unity',
      'exit-story-control',
    ]);
    expect(showFailure.arbitrator.exclusiveSource, isNull);

    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      if (call.method == 'switchToFlutter') {
        throw PlatformException(code: 'hide-failed');
      }
      return null;
    });
    final hideFailure = _StoryHarness(showFlutter: pageSwitcher.showFlutter);
    addTearDown(hideFailure.dispose);

    await hideFailure.service.showStoryMenu();
    await expectLater(
      hideFailure.service.exitScene(),
      throwsA(isA<PlatformException>()),
    );
    expect(hideFailure.calls, [
      'init',
      'pause-resonance',
      'enter-story-control',
      'show-unity',
      'exit-story-control',
      'show-flutter',
    ]);
    expect(hideFailure.arbitrator.exclusiveSource, isNull);
    expect(hideFailure.arbitrator.authorizedSource, isNull);
  });

  test(
    'story.entry.scene-bootstrap-sends-progress-and-cached-bluetooth-state',
    () async {
      final harness = _StoryHarness(
        checkpoints: const [
          StoryCheckpoint(
            storyId: 'story-1',
            checkpointId: '101',
            sectionId: 'section-1',
            isUnlocked: true,
          ),
        ],
      );
      addTearDown(harness.dispose);

      await harness.service.syncBluetoothState(
        connected: true,
        deviceModel: 'F220',
      );
      harness.sentMessages.clear();

      await harness.service.enterScene(
        characterId: 'character-1',
        sceneId: 'scene-1',
        storyId: 'story-1',
        unityStoryId: 7,
        permissions: const ['permission-1'],
      );

      expect(harness.calls, [
        'init',
        'pause-resonance',
        'enter-story-control',
        'show-unity',
      ]);
      expect(harness.sentMessages.map((message) => message.type), [
        FlutterToUnityMessages.enterScene,
        FlutterToUnityMessages.userProgress,
        FlutterToUnityMessages.restoreUnlockProgress,
        FlutterToUnityMessages.bluetoothState,
        FlutterToUnityMessages.bluetoothToggle,
      ]);
      final enter = harness.sentMessages.first;
      expect(enter.data['characterId'], 'character-1');
      expect(enter.data['sceneId'], 'scene-1');
      expect(enter.data['storyId'], 'story-1');
      expect(enter.data['unityStoryId'], 7);
      expect(enter.data['permissions'], ['permission-1']);
      expect(enter.data['checkpoints'], hasLength(1));
      expect(harness.repository.syncedStoryIds, ['story-1']);
    },
  );

  test('story.entry.init-or-show-failure-releases-exclusive-control', () async {
    final initFailure = _StoryHarness(initError: StateError('init failed'));
    addTearDown(initFailure.dispose);

    await expectLater(initFailure.service.showStoryMenu(), throwsStateError);
    expect(initFailure.calls, ['init']);

    final showFailure = _StoryHarness(showError: StateError('show failed'));
    addTearDown(showFailure.dispose);

    await expectLater(showFailure.service.showStoryMenu(), throwsStateError);
    expect(showFailure.calls, [
      'init',
      'pause-resonance',
      'enter-story-control',
      'show-unity',
      'exit-story-control',
    ]);
    expect(showFailure.arbitrator.exclusiveSource, isNull);
  });

  test('story.bridge.bluetooth-state-and-toggle-stay-synchronized', () async {
    final harness = _StoryHarness();
    addTearDown(harness.dispose);
    await harness.service.showStoryMenu();
    await harness.arbitrator.acquire(
      const BleOutputOwner('story'),
      exclusive: true,
      target: _testTarget,
    );
    harness.output.enabled = true;

    await harness.service.syncBluetoothState(
      connected: true,
      deviceModel: 'F220',
    );
    await harness.service.publishBluetoothUiStateToUnity();
    expect(harness.sentMessages.map((message) => message.type), [
      FlutterToUnityMessages.bluetoothState,
      FlutterToUnityMessages.bluetoothState,
      FlutterToUnityMessages.bluetoothToggle,
    ]);

    harness.messages.add(
      const UnityMessage(
        type: UnityToFlutterMessages.bluetoothSignal,
        data: {'swing': 40, 'vibration': 0},
      ),
    );
    await _flushUnityMessage();
    expect(harness.output.frames.last.levelOf(WaveformChannel.swing), 40);

    harness.messages.add(
      const UnityMessage(
        type: UnityToFlutterMessages.bluetoothToggle,
        data: {'enabled': false},
      ),
    );
    await _flushUnityMessage();
    expect(harness.output.frames.last.levelOf(WaveformChannel.swing), 0);

    harness.messages.add(
      const UnityMessage(type: UnityToFlutterMessages.bluetoothSignalEnded),
    );
    await _flushUnityMessage();
    expect(harness.output.frames.last.levelOf(WaveformChannel.vibration), 0);

    harness.messages.add(
      const UnityMessage(
        type: UnityToFlutterMessages.bluetoothSignal,
        data: {'swing': 50, 'vibration': 0},
      ),
    );
    await _flushUnityMessage();
    expect(harness.output.frames.last.levelOf(WaveformChannel.swing), 50);
  });

  test(
    'story.bridge.bluetooth-signal-without-authorization-is-dropped',
    () async {
      final harness = _StoryHarness();
      addTearDown(harness.dispose);

      await harness.service.handleUnityMessage(
        const UnityMessage(
          type: UnityToFlutterMessages.bluetoothSignal,
          data: {'swing': 40, 'vibration': 30},
        ),
      );

      expect(harness.output.frames, isEmpty);
    },
  );

  test(
    'story.bridge.participant-output-converts-unity-frame-and-timing',
    () async {
      final messages = StreamController<UnityMessage>();
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      )..activateSessionOutput();
      final output = _RecordingStoryOutput()..enabled = true;
      final service = StoryBridgeService(
        unityMessages: messages.stream,
        sendToUnity: (_) async {},
        initUnityEngine: () async {},
        showUnity: () async {},
        showFlutter: () async {},
        storyRepository: _FakeStoryRepository(),
        storyOutput: output,
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
      );
      addTearDown(() async {
        service.dispose();
        arbitrator.dispose();
        await messages.close();
        manager.dispose();
      });
      await service.showStoryMenu();
      service.prepareSignalSenderForUnity();
      await service.handleUnityMessage(
        const UnityMessage(
          type: UnityToFlutterMessages.bluetoothSignal,
          data: {
            'swing': 40,
            'vibration': 25,
            'durationMs': 0x1234,
            'delayMs': 100,
          },
        ),
      );

      expect(output.prepareCalls, 1);
      expect(output.frames, hasLength(1));
      expect(output.frames.single.levelOf(WaveformChannel.swing), 40);
      expect(output.frames.single.levelOf(WaveformChannel.vibration), 25);
      expect(output.frames.single.durationMs, 0x1234);
      expect(output.frames.single.delayMs, 100);
    },
  );

  test('story.bridge.exit-stops-output-and-drops-late-unity-signal', () async {
    final harness = _StoryHarness();
    addTearDown(harness.dispose);
    harness.output.enabled = true;
    await harness.service.showStoryMenu();
    await harness.service.handleUnityMessage(
      const UnityMessage(
        type: UnityToFlutterMessages.bluetoothSignal,
        data: {'swing': 60, 'vibration': 20},
      ),
    );
    await _flushUnityMessage();
    expect(harness.output.frames.last.isIdle, isFalse);

    await harness.service.exitScene();
    await _flushUnityMessage();
    expect(harness.output.frames.last.isIdle, isTrue);
    final frameCount = harness.output.frames.length;

    await harness.service.handleUnityMessage(
      const UnityMessage(
        type: UnityToFlutterMessages.bluetoothSignal,
        data: {'swing': 90, 'vibration': 90},
      ),
    );
    await _flushUnityMessage();
    expect(harness.output.frames, hasLength(frameCount));
  });

  test('story.bridge.story-complete-stops-current-output', () async {
    final harness = _StoryHarness();
    addTearDown(harness.dispose);
    harness.output.enabled = true;
    final entry = StoryCatalog.entries.first;
    await harness.service.enterScene(
      characterId: entry.characterId,
      sceneId: entry.sceneId,
      storyId: entry.storyId,
      unityStoryId: entry.unityStoryId,
    );
    await harness.service.handleUnityMessage(
      const UnityMessage(
        type: UnityToFlutterMessages.bluetoothSignal,
        data: {'swing': 50, 'vibration': 10},
      ),
    );
    await _flushUnityMessage();
    expect(harness.output.frames.last.isIdle, isFalse);

    await harness.service.handleUnityMessage(
      UnityMessage(
        type: UnityToFlutterMessages.storyComplete,
        data: {'storyId': entry.storyId},
      ),
    );
    await _flushUnityMessage();
    expect(harness.output.frames.last.isIdle, isTrue);
  });

  test('story.bridge.story-entered-restores-progress-for-menu-entry', () async {
    final entry = StoryCatalog.entries.first;
    final harness = _StoryHarness(
      checkpoints: [
        StoryCheckpoint(
          storyId: entry.storyId,
          checkpointId: '1',
          sectionId: 'section-1',
          isUnlocked: true,
        ),
      ],
    );
    addTearDown(harness.dispose);

    harness.messages.add(
      UnityMessage(
        type: UnityToFlutterMessages.storyEntered,
        data: {'storyId': entry.storyId, 'unityStoryId': entry.unityStoryId},
      ),
    );
    await _flushUnityMessage();

    expect(harness.repository.syncedStoryIds, [entry.storyId]);
    expect(harness.sentMessages.map((message) => message.type), [
      FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress,
    ]);
  });

  test(
    'story.bridge.config-ready-and-request-progress-publish-correct-scope',
    () async {
      final harness = _StoryHarness(
        checkpointsByStory: {
          'story-1': const [
            StoryCheckpoint(
              storyId: 'story-1',
              checkpointId: '1',
              sectionId: 'one',
              isUnlocked: true,
            ),
          ],
          'story-2': const [
            StoryCheckpoint(
              storyId: 'story-2',
              checkpointId: '2',
              sectionId: 'two',
              isUnlocked: true,
            ),
          ],
        },
      );
      addTearDown(harness.dispose);
      await harness.service.enterScene(
        characterId: 'character-1',
        sceneId: 'scene-1',
        storyId: 'story-1',
      );
      harness.sentMessages.clear();

      harness.messages.add(
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      await _flushUnityMessage();
      expect(harness.sentMessages.first.data['storyId'], 'story-1');

      harness.sentMessages.clear();
      harness.messages.add(
        const UnityMessage(
          type: UnityToFlutterMessages.requestUserProgress,
          data: {'storyId': 'story-2'},
        ),
      );
      await _flushUnityMessage();
      // An active scene deliberately scopes all menu-progress replies to itself.
      expect(harness.sentMessages.first.data['storyId'], 'story-1');

      final menuHarness = _StoryHarness(
        checkpointsByStory: {
          'story-2': const [
            StoryCheckpoint(
              storyId: 'story-2',
              checkpointId: '2',
              sectionId: 'two',
              isUnlocked: true,
            ),
          ],
        },
      );
      addTearDown(menuHarness.dispose);
      menuHarness.messages.add(
        const UnityMessage(
          type: UnityToFlutterMessages.requestUserProgress,
          data: {'storyId': 'story-2'},
        ),
      );
      await _flushUnityMessage();
      expect(menuHarness.sentMessages.first.data['storyId'], 'story-2');
    },
  );

  test(
    'story.bridge.progress-events-persist-and-invalidate-correctly',
    () async {
      final harness = _StoryHarness();
      addTearDown(harness.dispose);
      await harness.service.enterScene(
        characterId: 'character-1',
        sceneId: 'scene-1',
        storyId: 'story-1',
      );

      harness.messages.add(
        const UnityMessage(
          type: UnityToFlutterMessages.sectionComplete,
          data: {'sectionId': 'section-1'},
        ),
      );
      await _flushUnityMessage();
      harness.messages.add(
        const UnityMessage(
          type: UnityToFlutterMessages.checkpointReached,
          data: {'checkpointId': 'checkpoint-1', 'sectionId': 'section-1'},
        ),
      );
      await _flushUnityMessage();
      harness.messages.add(
        const UnityMessage(
          type: UnityToFlutterMessages.checkpointProgress,
          data: {'storyId': 'story-1', 'checkpointCode': 'checkpoint-2'},
        ),
      );
      await _flushUnityMessage();
      harness.messages.add(
        const UnityMessage(type: UnityToFlutterMessages.storyComplete),
      );
      await _flushUnityMessage();

      expect(harness.repository.savedProgress, hasLength(2));
      expect(harness.repository.savedCheckpoints, hasLength(2));
      expect(harness.repository.uploadedCheckpointIds, [
        'checkpoint-1',
        'checkpoint-2',
      ]);
      expect(harness.invalidatedProgress, [
        'character-1/story-1',
        'character-1/story-1',
      ]);
      expect(harness.invalidatedCheckpoints, [
        'story-1',
        'story-1',
        'story-1',
        'story-1',
        'story-1',
      ]);
    },
  );

  test('story.bridge.progress-upload-failure-keeps-local-state', () async {
    final harness = _StoryHarness(throwOnUpload: true);
    addTearDown(harness.dispose);
    await harness.service.enterScene(
      characterId: 'character-1',
      sceneId: 'scene-1',
      storyId: 'story-1',
    );

    harness.messages.add(
      const UnityMessage(
        type: UnityToFlutterMessages.checkpointProgress,
        data: {'storyId': 'story-1', 'checkpointCode': 'checkpoint-1'},
      ),
    );
    await _flushUnityMessage();

    expect(harness.repository.savedCheckpoints, hasLength(1));
    expect(
      harness.repository.savedCheckpoints.single.checkpointId,
      'checkpoint-1',
    );
    expect(harness.invalidatedCheckpoints, contains('story-1'));
  });

  test(
    'story.bridge.request-next-story-transitions-without-dropping-session',
    () async {
      final first = StoryCatalog.entries.first;
      final second = StoryCatalog.entries[1];
      final harness = _StoryHarness();
      addTearDown(harness.dispose);
      await harness.service.enterScene(
        characterId: first.characterId,
        sceneId: first.sceneId,
        storyId: first.storyId,
        unityStoryId: first.unityStoryId,
      );
      harness.sentMessages.clear();
      harness.messages.add(
        const UnityMessage(type: UnityToFlutterMessages.requestNextStory),
      );
      await _flushUnityMessage();

      expect(harness.repository.syncedStoryIds, [
        first.storyId,
        second.storyId,
      ]);
      expect(
        harness.sentMessages.first.type,
        FlutterToUnityMessages.enterScene,
      );
      expect(harness.sentMessages.first.data['storyId'], second.storyId);
    },
  );

  test(
    'story.bridge.request-next-story-ignores-terminal-or-unknown-story',
    () async {
      final last = StoryCatalog.entries.last;
      final harness = _StoryHarness();
      addTearDown(harness.dispose);
      await harness.service.enterScene(
        characterId: last.characterId,
        sceneId: last.sceneId,
        storyId: last.storyId,
        unityStoryId: last.unityStoryId,
      );
      harness.sentMessages.clear();
      harness.calls.clear();

      harness.messages.add(
        const UnityMessage(type: UnityToFlutterMessages.requestNextStory),
      );
      await _flushUnityMessage();
      expect(harness.sentMessages, isEmpty);
      expect(harness.calls, isEmpty);

      final unknownHarness = _StoryHarness();
      addTearDown(unknownHarness.dispose);
      await unknownHarness.service.enterScene(
        characterId: 'unknown-character',
        sceneId: 'unknown-scene',
        storyId: 'unknown-story',
      );
      unknownHarness.sentMessages.clear();
      unknownHarness.calls.clear();
      unknownHarness.messages.add(
        const UnityMessage(type: UnityToFlutterMessages.requestNextStory),
      );
      await _flushUnityMessage();
      expect(unknownHarness.sentMessages, isEmpty);
      expect(unknownHarness.calls, isEmpty);
    },
  );

  test('story.bridge.unknown-message-does-not-mutate-business-state', () async {
    final harness = _StoryHarness();
    addTearDown(harness.dispose);
    harness.arbitrator.beginExclusiveControl(SignalSource.story);

    await harness.service.handleUnityMessage(
      const UnityMessage(type: 'futureUnityMessage', data: {'value': 1}),
    );

    expect(harness.sentMessages, isEmpty);
    expect(harness.calls, isEmpty);
    expect(harness.arbitrator.exclusiveSource, SignalSource.story);
  });

  test(
    'story.bridge.inbound-message-contract.dispatches-every-supported-type',
    () async {
      final harness = _StoryHarness();
      addTearDown(harness.dispose);
      final supported = <UnityMessage>[
        const UnityMessage(type: UnityToFlutterMessages.bluetoothSignal),
        const UnityMessage(type: UnityToFlutterMessages.bluetoothToggle),
        const UnityMessage(type: UnityToFlutterMessages.bluetoothSignalEnded),
        const UnityMessage(type: UnityToFlutterMessages.sectionComplete),
        const UnityMessage(type: UnityToFlutterMessages.checkpointReached),
        const UnityMessage(type: UnityToFlutterMessages.animationState),
        const UnityMessage(type: UnityToFlutterMessages.requestExit),
        const UnityMessage(type: UnityToFlutterMessages.storyComplete),
        const UnityMessage(type: UnityToFlutterMessages.storyStateChanged),
        const UnityMessage(type: UnityToFlutterMessages.playCheckpoint),
        const UnityMessage(type: UnityToFlutterMessages.stopCheckpoint),
        const UnityMessage(type: UnityToFlutterMessages.playDialogue),
        const UnityMessage(type: UnityToFlutterMessages.stopDialogue),
        const UnityMessage(type: UnityToFlutterMessages.playMotionSubtitle),
        const UnityMessage(type: UnityToFlutterMessages.checkpointProgress),
        const UnityMessage(type: UnityToFlutterMessages.orientationRequest),
        const UnityMessage(type: UnityToFlutterMessages.enterSceneAck),
        const UnityMessage(type: UnityToFlutterMessages.storyEntered),
        const UnityMessage(type: UnityToFlutterMessages.requestNextStory),
        const UnityMessage(type: UnityToFlutterMessages.unityReady),
        const UnityMessage(type: UnityToFlutterMessages.configReady),
        const UnityMessage(type: UnityToFlutterMessages.requestUserProgress),
      ];

      for (final message in supported) {
        await harness.service.handleUnityMessage(message);
      }
      final sentBeforeUnknown = harness.sentMessages.length;
      await harness.service.handleUnityMessage(
        const UnityMessage(type: 'unknown-contract-message'),
      );

      expect(harness.sentMessages.length, sentBeforeUnknown);
    },
  );

  test('story.bridge.config-ready-is-idempotent-per-unity-visit', () async {
    final harness = _StoryHarness();
    addTearDown(harness.dispose);
    harness.service.onUnitySurfaceShown();

    await harness.service.handleUnityMessage(
      const UnityMessage(type: UnityToFlutterMessages.configReady),
    );
    await harness.service.handleUnityMessage(
      const UnityMessage(type: UnityToFlutterMessages.configReady),
    );

    expect(
      harness.sentMessages.where(
        (message) => message.type == FlutterToUnityMessages.userProgress,
      ),
      hasLength(StoryCatalog.entries.length),
    );
    expect(
      harness.sentMessages.where(
        (message) =>
            message.type == FlutterToUnityMessages.restoreUnlockProgress,
      ),
      hasLength(StoryCatalog.entries.length),
    );
  });

  test(
    'story.bridge.progress-payload.contract-for-every-catalog-story',
    () async {
      final harness = _StoryHarness();
      addTearDown(harness.dispose);
      await harness.service.handleUnityMessage(
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );

      final progress =
          harness.sentMessages
              .where(
                (message) =>
                    message.type == FlutterToUnityMessages.userProgress,
              )
              .toList();
      final restore =
          harness.sentMessages
              .where(
                (message) =>
                    message.type ==
                    FlutterToUnityMessages.restoreUnlockProgress,
              )
              .toList();
      expect(
        progress.map((message) => message.data['storyId']),
        StoryCatalog.entries.map((entry) => entry.storyId),
      );
      expect(
        restore.map((message) => message.data['storyId']),
        StoryCatalog.entries.map((entry) => entry.storyId),
      );
      for (final message in progress) {
        expect(message.data['checkpoints'], isA<List<dynamic>>());
      }
      for (final message in restore) {
        final payload =
            jsonDecode(message.data['payloadJson']! as String)
                as Map<String, dynamic>;
        expect(payload['checkpoints'], isA<List<dynamic>>());
      }
    },
  );

  test('story.bridge.send-failure-does-not-stop-later-progress-sync', () async {
    var fails = true;
    final harness = _StoryHarness(
      sendToUnity: (message) async {
        if (fails && message.type == FlutterToUnityMessages.userProgress) {
          fails = false;
          throw PlatformException(code: 'transient-send-failure');
        }
      },
    );
    addTearDown(harness.dispose);

    await harness.service.handleUnityMessage(
      const UnityMessage(type: UnityToFlutterMessages.requestUserProgress),
    );
    await harness.service.handleUnityMessage(
      const UnityMessage(type: UnityToFlutterMessages.requestUserProgress),
    );

    expect(
      harness.sentMessages.where(
        (message) => message.type == FlutterToUnityMessages.userProgress,
      ),
      isNotEmpty,
    );
  });

  test('story.bridge.config-ready.failure-retries-within-visit', () async {
    var fails = true;
    final harness = _StoryHarness(
      sendToUnity: (message) async {
        if (fails && message.type == FlutterToUnityMessages.userProgress) {
          fails = false;
          throw PlatformException(code: 'transient-send-failure');
        }
      },
    );
    addTearDown(harness.dispose);
    harness.service.onUnitySurfaceShown();

    final first = await harness.service.handleUnityMessage(
      const UnityMessage(type: UnityToFlutterMessages.configReady),
    );
    final second = await harness.service.handleUnityMessage(
      const UnityMessage(type: UnityToFlutterMessages.configReady),
    );

    expect(first, isFalse);
    expect(second, isTrue);
    expect(
      harness.sentMessages.where(
        (message) =>
            message.type == FlutterToUnityMessages.restoreUnlockProgress,
      ),
      hasLength(StoryCatalog.entries.length),
    );
  });
}

const _testTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'test-logical-device',
  connectionSessionId: 1,
);

Future<void> _flushUnityMessage() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class _StoryHarness {
  _StoryHarness({
    List<StoryCheckpoint> checkpoints = const [],
    Map<String, List<StoryCheckpoint>> checkpointsByStory = const {},
    Object? initError,
    Object? showError,
    Object? showFlutterError,
    Future<void> Function()? showUnity,
    Future<void> Function()? showFlutter,
    Future<void> Function(UnityMessage message)? sendToUnity,
    bool throwOnUpload = false,
  }) : repository = _FakeStoryRepository(
         checkpoints: checkpoints,
         checkpointsByStory: checkpointsByStory,
         throwOnUpload: throwOnUpload,
       ),
       manager = _FakeBleConnectionManager(),
       messages = StreamController<UnityMessage>() {
    arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    arbitrator.activateSessionOutput();
    service = StoryBridgeService(
      unityMessages: messages.stream,
      sendToUnity: (message) async {
        sentMessages.add(message);
        await sendToUnity?.call(message);
      },
      initUnityEngine: () async {
        calls.add('init');
        if (initError != null) throw initError;
      },
      showUnity: () async {
        calls.add('show-unity');
        if (showUnity != null) return showUnity();
        if (showError != null) throw showError;
      },
      showFlutter: () async {
        calls.add('show-flutter');
        if (showFlutter != null) return showFlutter();
        if (showFlutterError != null) throw showFlutterError;
      },
      storyRepository: repository,
      storyOutput: output,
      pauseResonancePlayback: () async => calls.add('pause-resonance'),
      enterStoryControl: () async {
        calls.add('enter-story-control');
        arbitrator.beginExclusiveControl(SignalSource.story);
      },
      exitStoryControl: () {
        calls.add('exit-story-control');
        arbitrator.endExclusiveControl(SignalSource.story);
        arbitrator.authorizeSource(null);
      },
      invalidateStoryProgress:
          (characterId, storyId) =>
              invalidatedProgress.add('$characterId/$storyId'),
      invalidateStoryCheckpoints: invalidatedCheckpoints.add,
    );
  }

  final _FakeStoryRepository repository;
  final _FakeBleConnectionManager manager;
  final StreamController<UnityMessage> messages;
  final calls = <String>[];
  final sentMessages = <UnityMessage>[];
  final invalidatedProgress = <String>[];
  final invalidatedCheckpoints = <String>[];
  final output = _RecordingStoryOutput();
  late final BleSignalArbitrator arbitrator;
  late final StoryBridgeService service;

  Future<void> dispose() async {
    service.dispose();
    arbitrator.dispose();
    await messages.close();
    manager.dispose();
  }
}

class _RecordingStoryOutput implements DeviceStorySignalOutput {
  var enabled = false;
  var prepareCalls = 0;
  final frames = <DeviceSignalFrame>[];

  @override
  DeviceOutputProducerId get producer => DeviceOutputProducerId('story-test');

  @override
  DeviceSignalControlTarget get target => const DeviceSignalControlTarget(
    logicalDeviceId: 'story-test',
    connectionSessionId: 1,
  );

  @override
  Future<void> prepare() async {
    prepareCalls++;
  }

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    if (!enabled) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    frames.add(frame);
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() =>
      submit(DeviceSignalFrame(levels: const {}));
}

class _FakeBleConnectionManager extends BleConnectionManager {
  @override
  Stream<BleConnectionState> get connectionStateStream => const Stream.empty();

  @override
  bool get isConnected => true;
}

class _FakeStoryRepository implements StoryRepository {
  _FakeStoryRepository({
    List<StoryCheckpoint> checkpoints = const [],
    Map<String, List<StoryCheckpoint>> checkpointsByStory = const {},
    this.throwOnUpload = false,
  }) : _defaultCheckpoints = checkpoints,
       _checkpointsByStory = checkpointsByStory;

  final List<StoryCheckpoint> _defaultCheckpoints;
  final Map<String, List<StoryCheckpoint>> _checkpointsByStory;
  final bool throwOnUpload;
  final savedProgress = <StoryProgress>[];
  final savedCheckpoints = <StoryCheckpoint>[];
  final syncedStoryIds = <String>[];
  final uploadedCheckpointIds = <String>[];

  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async =>
      _checkpointsByStory[storyId] ?? _defaultCheckpoints;

  @override
  Future<StoryProgress?> getProgress(
    String characterId,
    String storyId,
  ) async => null;

  @override
  Future<void> flushPendingCheckpointUploads() async {}

  @override
  Future<void> cancelPendingCheckpointUploads() async {}

  @override
  Future<void> pullAllStoryProgressFromServer() async {}

  @override
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint) async {
    savedCheckpoints.add(checkpoint);
  }

  @override
  Future<void> saveProgress(StoryProgress progress) async {
    savedProgress.add(progress);
  }

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async {
    syncedStoryIds.add(storyId);
    return getCheckpoints(storyId);
  }

  @override
  Future<void> unlockCheckpoint(String storyId, String checkpointId) async {}

  @override
  Future<void> uploadCheckpointProgress({
    required String storyId,
    required String checkpointId,
    int? checkpointOrder,
    String? roleCode,
  }) async {
    uploadedCheckpointIds.add(checkpointId);
    if (throwOnUpload) throw StateError('upload failed');
  }
}
