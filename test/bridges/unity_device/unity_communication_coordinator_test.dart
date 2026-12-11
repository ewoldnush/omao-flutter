import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';

final class _Clock implements UnityDeviceClock {
  _Clock(this.now);
  final int Function() now;
  @override
  int get elapsedMilliseconds => now();
}

UnityHostEvent _event(String type, UnityHostStateEnvelope envelope, {bool? ready}) =>
    UnityHostEvent.fromMap({
      'type': type, 'entryOperationId': '1:1:1', 'hostVisitToken': envelope.hostVisitToken,
      if (type == 'hostState') 'canRelay': ready else ...{
        'availabilityRevision': envelope.availabilityRevision,
        'attemptId': envelope.attemptId,
        'closedSyncGeneration': envelope.closedSyncGeneration,
      },
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bridge.communication.next-entry.preserves-startup-deadline', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      coordinator.begin(bridge.currentOperation!);
      time.elapse(const Duration(seconds: 10));
      bridge.nextStory(visit);
      expect(coordinator.continueEntry(bridge.currentOperation!), isTrue);
      time.elapse(const Duration(milliseconds: 19999));
      expect(coordinator.fault, isNull);
      time.elapse(const Duration(milliseconds: 1));
      expect(coordinator.fault, UnityCommunicationFault.startupUnknown);
      coordinator.end();
    });
  });

  test('bridge.communication.next-entry.preserves-relay-deadline', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (envelope) async =>
          UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true));
      time.flushMicrotasks();
      expect(coordinator.relayDeadlineMs, 2000);
      time.elapse(const Duration(seconds: 1));
      bridge.nextStory(visit);
      expect(coordinator.continueEntry(bridge.currentOperation!), isTrue);
      time.flushMicrotasks();
      expect(coordinator.relayDeadlineMs, 2000);
      time.elapse(const Duration(milliseconds: 999));
      expect(coordinator.fault, isNull);
      time.elapse(const Duration(milliseconds: 1));
      expect(coordinator.fault, UnityCommunicationFault.relayUnknown);
      coordinator.end();
    });
  });

  Future<void> verifyProductionIngress(bool cutover) async {
      const channel = MethodChannel('com.omao/unity');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final transport = UnityBridge();
      final bridge = UnityDeviceBridge(clock: _Clock(() => 0));
      final container = ProviderContainer(overrides: [
        unityBridgeProvider.overrideWith((ref) => transport),
        unityDeviceBridgeProvider.overrideWithValue(bridge),
        if (!cutover) unityDeviceIngressCutoverProvider.overrideWithValue(false),
      ]);
      container.read(unityDeviceCommunicationProvider);
      final broadcast = <String>[];
      final subscription = transport.messages.listen((message) => broadcast.add(message.type));
      addTearDown(() async {
        container.dispose();
        await subscription.cancel();
        transport.dispose();
      });
      for (final raw in [
        '{"type":"bluetoothToggle","data":{"enabled":true}}',
        '{"type":"bluetoothSignal","data":{"swing":10}}',
        '{"type":"bluetoothSignalEnded","data":{}}',
        '{"type":"unityReady","data":{}}',
        '{"type":"requestExit","data":{}}',
      ]) {
        await messenger.handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(MethodCall('onUnityMessage', raw)), (_) {});
      }
      await Future<void>.delayed(Duration.zero);
      expect(bridge.rejectedStarts, 2);
      expect(broadcast, cutover
          ? [UnityToFlutterMessages.unityReady, UnityToFlutterMessages.requestExit]
          : [UnityToFlutterMessages.bluetoothToggle, UnityToFlutterMessages.bluetoothSignal,
             UnityToFlutterMessages.bluetoothSignalEnded, UnityToFlutterMessages.unityReady,
             UnityToFlutterMessages.requestExit]);
  }
  test('bridge.communication.production-cutover.consumes-device-messages', () => verifyProductionIngress(true));
  test('bridge.communication.production-shadow.preserves-legacy-broadcast', () => verifyProductionIngress(false));

  test('bridge.communication.device-consumer.stops-legacy-broadcast', () async {
    const channel = MethodChannel('com.omao/unity');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final transport = UnityBridge();
    final bridge = UnityDeviceBridge(clock: _Clock(() => 0));
    final coordinator = UnityCommunicationCoordinator(bridge: bridge,
      nowMs: () => 0, submit: transport.submitUnityState);
    final unregister = transport.setIngressConsumer(clock: () => 0,
      consumer: coordinator.consumeDeviceIngress);
    final broadcast = <String>[];
    final subscription = transport.messages.listen((message) => broadcast.add(message.type));
    addTearDown(() async {
      unregister();
      coordinator.end();
      await subscription.cancel();
      transport.dispose();
    });
    for (final raw in [
      '{"type":"bluetoothToggle","data":{"enabled":true}}',
      '{"type":"bluetoothSignal","data":{"swing":10}}',
      '{"type":"bluetoothSignalEnded","data":{}}',
      '{"type":"unityReady","data":{}}',
      '{"type":"requestExit","data":{}}',
    ]) {
      await messenger.handlePlatformMessage(channel.name,
        channel.codec.encodeMethodCall(MethodCall('onUnityMessage', raw)), (_) {});
    }
    await Future<void>.delayed(Duration.zero);
    expect(broadcast, [UnityToFlutterMessages.unityReady, UnityToFlutterMessages.requestExit]);
    expect(bridge.playbackEnabled, isFalse);
  });

  test('bridge.communication.relay-before-ack.accepts-current-proof', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds, submit: (envelope) {
          attempts.add(envelope);
          final completion = Completer<UnityHostSubmissionResult>();
          completions.add(completion);
          return completion.future;
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      expect(coordinator.begin(operation), isTrue);
      async.elapse(const Duration(seconds: 3));
      expect(attempts, isEmpty);
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false)), isTrue);
      final sent = attempts.first;
      coordinator.handleHostEvent(_event('relayCompleted', sent));
      expect(coordinator.initialClosed, isTrue);
      expect(coordinator.fault, isNull);
      expect(coordinator.pump.inFlightCount, 1);
      completions.first.complete(UnityHostSubmissionResult(hostVisitToken: sent.hostVisitToken,
        availabilityRevision: sent.availabilityRevision, attemptId: sent.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      expect(coordinator.initialClosed, isTrue);
      expect(coordinator.fault, isNull);
      coordinator.end();
    });
  });

  test('bridge.communication.cold-start.observes-relay-after-ready', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds, submit: (envelope) {
          attempts.add(envelope);
          final completion = Completer<UnityHostSubmissionResult>();
          completions.add(completion);
          return completion.future;
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false));
      final sent = attempts.first;
      completions.first.complete(UnityHostSubmissionResult(hostVisitToken: sent.hostVisitToken,
        availabilityRevision: sent.availabilityRevision, attemptId: sent.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 6));
      expect(coordinator.fault, isNull);
      expect(coordinator.relayDeadlineMs, isNull);
      coordinator.handleHostEvent(_event('hostState', sent, ready: true));
      expect(coordinator.relayDeadlineMs, 8000);
      async.elapse(const Duration(seconds: 2));
      expect(coordinator.fault, UnityCommunicationFault.relayUnknown);
      expect(bridge.playbackEnabled, isFalse);
      expect(coordinator.recover(operation), isTrue);
      expect(coordinator.closedSyncGeneration, 2);
      coordinator.handleHostEvent(_event('relayCompleted', sent));
      expect(coordinator.initialClosed, isFalse);
      coordinator.end();
    });
  });

  test('bridge.communication.handshake-timeout.rejects-late-token', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      bridge.beginVisit(const UnityDeviceVisit(sessionGeneration: 1, token: 1));
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      async.elapse(const Duration(seconds: 30));
      expect(coordinator.fault, UnityCommunicationFault.startupUnknown);
      expect(coordinator.pump.inFlightCount, 0);
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true)), isFalse);
      expect(coordinator.recover(operation), isTrue);
      expect(coordinator.entryOperationId, '1:1:2');
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true)), isFalse);
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:2', hostVisitToken: 8, canRelay: true)), isTrue);
      coordinator.end();
    });
  });

  test('bridge.communication.early-host-state.waits-for-matching-handshake', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds, submit: (envelope) async {
          sent.add(envelope);
          return UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      bridge.beginVisit(const UnityDeviceVisit(sessionGeneration: 1, token: 1));
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'hostState', 'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': true,
      }));
      async.elapse(const Duration(seconds: 3));
      expect(sent, isEmpty);
      expect(coordinator.fault, isNull);
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false)), isTrue);
      async.flushMicrotasks();
      expect(sent, hasLength(1));
      expect(coordinator.relayDeadlineMs, 5000);
      coordinator.end();
    });
  });

  test('bridge.communication.old-host-events.cannot-affect-new-visit', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => time.elapsed.inMilliseconds,
        submit: (envelope) { attempts.add(envelope); final pending = Completer<UnityHostSubmissionResult>();
          completions.add(pending); return pending.future; });
      const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const second = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      bridge.beginVisit(first);
      final firstOperation = bridge.currentOperation!;
      coordinator.begin(firstOperation);
      coordinator.bindHandshake(firstOperation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true));
      final old = attempts.single;
      coordinator.end();
      bridge.endVisit(first);
      bridge.beginVisit(second);
      final nextOperation = bridge.currentOperation!;
      coordinator.begin(nextOperation);
      coordinator.bindHandshake(nextOperation, const UnityHostHandshake(
        entryOperationId: '1:2:2', hostVisitToken: 8, canRelay: true));
      coordinator.handleHostEvent(_event('hostState', old, ready: false));
      coordinator.handleHostEvent(_event('relayCompleted', old));
      expect(coordinator.fault, isNull);
      expect(coordinator.initialClosed, isFalse);
      completions.first.complete(UnityHostSubmissionResult(hostVisitToken: old.hostVisitToken,
        availabilityRevision: old.availabilityRevision, attemptId: old.attemptId,
        status: UnityHostSubmissionStatus.queued));
      time.flushMicrotasks();
      expect(attempts, hasLength(2));
      final next = attempts.last;
      coordinator.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'relayCompleted', 'entryOperationId': '1:2:2', 'hostVisitToken': 8,
        'availabilityRevision': next.availabilityRevision, 'attemptId': next.attemptId,
        'closedSyncGeneration': next.closedSyncGeneration,
      }));
      expect(coordinator.initialClosed, isTrue);
      expect(bridge.visit?.token, second.token);
      coordinator.end();
      bridge.endVisit(second);
    });
  });

  test('bridge.communication.late-proof.cannot-beat-absolute-deadline', () {
    fakeAsync((async) {
      var clockMs = 0;
      final bridge = UnityDeviceBridge(clock: _Clock(() => clockMs));
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => clockMs,
        submit: (envelope) {
          attempts.add(envelope);
          final completion = Completer<UnityHostSubmissionResult>();
          completions.add(completion);
          return completion.future;
        });
      bridge.beginVisit(const UnityDeviceVisit(sessionGeneration: 1, token: 1));
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true));
      final envelope = attempts.single;
      completions.single.complete(UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
        availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      expect(coordinator.relayDeadlineMs, 2000);
      // Advance the monotonic clock without executing the scheduled timer.
      clockMs = 2000;
      coordinator.handleHostEvent(_event('relayCompleted', envelope));
      expect(coordinator.initialClosed, isFalse);
      expect(coordinator.fault, UnityCommunicationFault.relayUnknown);
      coordinator.end();
    });
  });
}
