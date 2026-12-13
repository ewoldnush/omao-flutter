import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/native_bridge.dart';
import 'package:omao_app/core/platform/story_data_dispatch.dart';
import 'package:omao_app/core/platform/unity_message.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = MethodChannel('com.omao/native');
  const unity = MethodChannel('com.omao/unity');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(native, null);
    messenger.setMockMethodCallHandler(unity, null);
  });

  test('core.story-dispatch.identity-and-outcome.distinguishes-unknown', () async {
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'queryUnityHostAdmission') {
        return {'status': 'idle', 'nativeIncarnation': 'dispatch-test', 'admissionRevision': 1};
      }
      if (call.method == 'beginUnityVisit') {
        return {'entryOperationId': '23:1:1', 'hostVisitToken': 7, 'canRelay': false};
      }
      return null;
    });
    final bridge = NativeBridge();
    await bridge.beginUnityVisit('23:1:1');
    var status = 'relayed';
    var mismatch = false;
    messenger.setMockMethodCallHandler(unity, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      expect(args['dispatchOperationId'], '23:1:1:${args['dispatchSequence']}');
      return {...args, if (mismatch) 'hostVisitToken': 8, 'status': status};
    });
    const message = UnityMessage(type: FlutterToUnityMessages.enterScene);
    final first = await bridge.relayStorySceneMessage('23:1:1', 2, 1, message);
    expect(first.outcome, StoryDataRelayOutcome.relayed);
    expect(first.nativeIncarnation, 'dispatch-test');
    expect(first.hostVisitToken, 7);
    status = 'not_ready';
    expect((await bridge.relayStorySceneMessage('23:1:1', 2, 2, message)).outcome,
      StoryDataRelayOutcome.rejected);
    status = 'retired_unknown';
    expect((await bridge.relayStorySceneMessage('23:1:1', 2, 3, message)).outcome,
      StoryDataRelayOutcome.retiredUnknown);
    mismatch = true;
    status = 'relayed';
    expect((await bridge.relayStorySceneMessage('23:1:1', 2, 4, message)).outcome,
      StoryDataRelayOutcome.unknown);
    messenger.setMockMethodCallHandler(unity, (_) async => throw PlatformException(code: 'lost'));
    expect((await bridge.relayStorySceneMessage('23:1:1', 2, 5, message)).outcome,
      StoryDataRelayOutcome.unknown);
  });

  test('core.story-dispatch.slot.survives-adapter-replacement', () async {
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'queryUnityHostAdmission') {
        return {'status': 'idle', 'nativeIncarnation': 'slot-test', 'admissionRevision': 1};
      }
      if (call.method == 'beginUnityVisit') {
        return {'entryOperationId': '24:1:1', 'hostVisitToken': 9, 'canRelay': false};
      }
      return null;
    });
    await NativeBridge().beginUnityVisit('24:1:1');
    final pending = Completer<void>();
    var submitted = 0;
    messenger.setMockMethodCallHandler(unity, (call) async {
      submitted++;
      final args = Map<String, dynamic>.from(call.arguments as Map);
      await pending.future;
      return {...args, 'status': 'relayed'};
    });
    const message = UnityMessage(type: FlutterToUnityMessages.enterScene);
    final first = NativeBridge().relayStorySceneMessage('24:1:1', 1, 1, message);
    await Future<void>.value();
    final busy = await NativeBridge().relayStorySceneMessage('24:1:1', 1, 2, message);
    expect(busy.outcome, StoryDataRelayOutcome.busy);
    expect(busy.platformSubmitted, isFalse);
    expect(submitted, 1);
    pending.complete();
    expect((await first).outcome, StoryDataRelayOutcome.relayed);
    expect((await NativeBridge().relayStorySceneMessage('24:1:1', 1, 3, message)).outcome,
      StoryDataRelayOutcome.relayed);
    expect(submitted, 2);
  });

  test('core.story-dispatch.catalog.carries-scope-and-rejects-enter-scene', () async {
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'queryUnityHostAdmission') {
        return {'status': 'idle', 'nativeIncarnation': 'catalog-test', 'admissionRevision': 1};
      }
      if (call.method == 'beginUnityVisit') {
        return {'entryOperationId': '25:1:1', 'hostVisitToken': 11, 'canRelay': false};
      }
      return null;
    });
    final bridge = NativeBridge();
    await bridge.beginUnityVisit('25:1:1');
    var calls = 0;
    messenger.setMockMethodCallHandler(unity, (call) async {
      calls++;
      final args = Map<String, dynamic>.from(call.arguments as Map);
      expect(args['scope'], 'catalog');
      expect(args['sceneGeneration'], 0);
      expect(args['dispatchSequence'], 12);
      return {...args, 'status': 'relayed'};
    });
    final progress = await bridge.relayStoryCatalogMessage('25:1:1', 12,
      const UnityMessage(type: FlutterToUnityMessages.userProgress));
    expect(progress.scope, StoryDataScope.catalog);
    expect(progress.outcome, StoryDataRelayOutcome.relayed);
    final illegal = await bridge.relayStoryCatalogMessage('25:1:1', 13,
      const UnityMessage(type: FlutterToUnityMessages.enterScene));
    expect(illegal.outcome, StoryDataRelayOutcome.notAttempted);
    expect(calls, 1);
  });

  test('core.story-dispatch.receipt.rejects-every-mismatched-identity', () async {
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'queryUnityHostAdmission') {
        return {'status': 'idle', 'nativeIncarnation': 'identity-test', 'admissionRevision': 1};
      }
      if (call.method == 'beginUnityVisit') {
        return {'entryOperationId': '26:1:1', 'hostVisitToken': 12, 'canRelay': false};
      }
      return null;
    });
    final bridge = NativeBridge();
    await bridge.beginUnityVisit('26:1:1');
    final mismatches = <String, Object>{'entryOperationId': '26:2:2',
      'nativeIncarnation': 'other', 'hostVisitToken': 13, 'sceneGeneration': 2,
      'dispatchSequence': 99, 'dispatchOperationId': 'other:1', 'scope': 'catalog'};
    String? field;
    messenger.setMockMethodCallHandler(unity, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      return {...args, 'status': 'relayed', if (field != null) field!: mismatches[field!]};
    });
    var sequence = 0;
    for (final key in mismatches.keys) {
      field = key;
      final result = await bridge.relayStorySceneMessage('26:1:1', 1, ++sequence,
        const UnityMessage(type: FlutterToUnityMessages.enterScene));
      expect(result.outcome, StoryDataRelayOutcome.unknown, reason: key);
      expect(result.platformSubmitted, isTrue, reason: key);
    }
  });

  test('core.story-dispatch.pending-send.does-not-block-terminal', () async {
    final pending = Completer<void>();
    final sendStarted = Completer<void>();
    var terminalCalls = 0;
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'queryUnityHostAdmission') {
        return {'status': 'idle', 'nativeIncarnation': 'independent-slots', 'admissionRevision': 1};
      }
      if (call.method == 'beginUnityVisit') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        return {'entryOperationId': args['entryOperationId'], 'hostVisitToken': 14, 'canRelay': false};
      }
      if (call.method == 'finishUnityVisit') {
        terminalCalls++;
        final args = Map<String, dynamic>.from(call.arguments as Map);
        expect(args['entryOperationId'], '27:1:1');
        expect(args['hostVisitToken'], 14);
        return {'notification': 'unknown', 'hostState': 'ended'};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(unity, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      if (!sendStarted.isCompleted) sendStarted.complete();
      await pending.future;
      return {...args, 'status': 'relayed'};
    });
    final bridge = NativeBridge();
    await bridge.beginUnityVisit('27:1:1');
    final send = bridge.relayStorySceneMessage('27:1:1', 1, 1,
      const UnityMessage(type: FlutterToUnityMessages.enterScene));
    await sendStarted.future;
    final terminal = await bridge.finishUnityVisit('27:1:1', notifyUnity: true);
    expect(terminal.hostState, 'ended');
    expect(terminalCalls, 1);
    await bridge.beginUnityVisit('27:2:2');
    final blocked = await bridge.relayStoryCatalogMessage('27:2:2', 2,
      const UnityMessage(type: FlutterToUnityMessages.userProgress));
    expect(blocked.outcome, StoryDataRelayOutcome.busy);
    expect(blocked.platformSubmitted, isFalse);
    pending.complete();
    expect((await send).outcome, StoryDataRelayOutcome.relayed);
    expect((await bridge.relayStoryCatalogMessage('27:2:2', 3,
      const UnityMessage(type: FlutterToUnityMessages.userProgress))).outcome, StoryDataRelayOutcome.relayed);
  });
}

