import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';

final class _Clock implements UnityDeviceClock {
  _Clock(this.now);
  final int Function() now;
  @override
  int get elapsedMilliseconds => now();
}

void main() {
  test('bridge.host.handshake.binds-while-show-pending', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (envelope) {
          sent.add(envelope);
          return Completer<UnityHostSubmissionResult>().future;
        });
      final showing = Completer<void>();
      final calls = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: false),
        show: (id) { calls.add(id); return showing.future; }, cancel: (_) async {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      expect(lifecycle.begin(visit), isTrue);
      bool? shown;
      lifecycle.showVisit(visit).then((value) => shown = value);
      time.flushMicrotasks();
      expect(calls, ['1:1:1']);
      expect(showing.isCompleted, isFalse);
      expect(shown, isNull);
      expect(bridge.shown, isFalse);
      expect(sent.single.hostVisitToken, 7);
      expect(sent.single.canAcceptStart, isFalse);
      lifecycle.end(visit);
      bridge.endVisit(visit);
      communication.end();
    });
  });

  test('bridge.host.handshake-timeout.cancels-original-entry', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final pending = Completer<UnityHostHandshake>();
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (_) => pending.future, show: (_) async {},
        cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      expect(lifecycle.begin(visit), isTrue);
      async.elapse(const Duration(seconds: 30));
      async.flushMicrotasks();
      expect(cancelled, ['1:1:1']);
      expect(communication.fault, UnityCommunicationFault.startupUnknown);
      expect(communication.pump.inFlightCount, 0);
      lifecycle.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.recovery.replaces-unbound-handshake-identity', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final handshakes = <String, Completer<UnityHostHandshake>>{};
      final cancelled = <String>[];
      final shown = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) => (handshakes[id] = Completer<UnityHostHandshake>()).future,
        show: (id) async { shown.add(id); }, cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      expect(lifecycle.begin(visit), isTrue);
      time.elapse(const Duration(seconds: 30));
      time.flushMicrotasks();
      expect(communication.fault, UnityCommunicationFault.startupUnknown);
      expect(lifecycle.recover(visit), isTrue);
      expect(handshakes.keys, ['1:1:1', '1:1:2']);
      handshakes['1:1:1']!.complete(const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false));
      time.flushMicrotasks();
      expect(communication.entryOperationId, '1:1:2');
      expect(cancelled, contains('1:1:1'));
      handshakes['1:1:2']!.complete(const UnityHostHandshake(
        entryOperationId: '1:1:2', hostVisitToken: 8, canRelay: false));
      time.flushMicrotasks();
      bool? didShow;
      lifecycle.showVisit(visit).then((value) => didShow = value);
      time.flushMicrotasks();
      expect(didShow, isTrue);
      expect(shown, ['1:1:2']);
      lifecycle.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.late-show.checks-original-startup-deadline', () {
    fakeAsync((time) {
      var now = 0;
      final bridge = UnityDeviceBridge(clock: _Clock(() => now));
      final communication = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => now,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final showing = Completer<void>();
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: false),
        show: (_) => showing.future, cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      lifecycle.begin(visit);
      time.flushMicrotasks();
      bool? result;
      lifecycle.showVisit(visit).then((value) => result = value);
      time.flushMicrotasks();
      now = 30000; // Timer remains queued; the result must check the clock itself.
      showing.complete();
      time.flushMicrotasks();
      expect(result, isFalse);
      expect(bridge.shown, isFalse);
      expect(communication.fault, UnityCommunicationFault.startupUnknown);
      expect(cancelled, contains('1:1:1'));
      lifecycle.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.inactive-account.rejects-handshake-before-session-event', () {
    fakeAsync((time) {
      var active = true;
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds),
        isActiveSession: (_) => active);
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final handshake = Completer<UnityHostHandshake>();
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (_) => handshake.future, show: (_) async {}, cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      lifecycle.begin(visit);
      active = false;
      handshake.complete(const UnityHostHandshake(entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true));
      time.flushMicrotasks();
      expect(communication.pump.inFlightCount, 0);
      expect(cancelled, ['1:1:1']);
      expect(bridge.shown, isFalse);
      lifecycle.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.handshake-after-exit.cannot-bind-new-visit', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds,
        submit: (envelope) async => UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
          availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
          status: UnityHostSubmissionStatus.queued));
      final handshakes = <String, Completer<UnityHostHandshake>>{};
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) => (handshakes[id] = Completer<UnityHostHandshake>()).future,
        show: (_) async {}, cancel: (id) async { cancelled.add(id); });
      const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const second = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      bridge.beginVisit(first);
      expect(lifecycle.begin(first), isTrue);
      expect(lifecycle.end(first), isTrue);
      bridge.endVisit(first);
      bridge.beginVisit(second);
      expect(lifecycle.begin(second), isTrue);
      handshakes['1:1:1']!.complete(const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 10, canRelay: false));
      async.flushMicrotasks();
      expect(cancelled, ['1:1:1', '1:1:1']);
      expect(bridge.visit?.token, 2);
      handshakes['1:2:2']!.complete(const UnityHostHandshake(
        entryOperationId: '1:2:2', hostVisitToken: 11, canRelay: false));
      async.flushMicrotasks();
      expect(communication.entryOperationId, '1:2:2');
      expect(lifecycle.end(first), isFalse);
      expect(bridge.visit?.token, 2);
      lifecycle.end(second);
      bridge.endVisit(second);
    });
  });

  test('bridge.host.show-after-exit.cancels-only-original-entry', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds,
        submit: (envelope) async => UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
          availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
          status: UnityHostSubmissionStatus.queued));
      final showing = Completer<void>();
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: false),
        show: (_) => showing.future, cancel: (id) async { cancelled.add(id); });
      const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const second = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      bridge.beginVisit(first);
      lifecycle.begin(first);
      async.flushMicrotasks();
      bool? shown;
      lifecycle.showVisit(first).then((value) => shown = value);
      async.flushMicrotasks();
      lifecycle.end(first);
      bridge.endVisit(first);
      bridge.beginVisit(second);
      lifecycle.begin(second);
      async.flushMicrotasks();
      showing.complete();
      async.flushMicrotasks();
      expect(shown, isFalse);
      expect(cancelled.where((entry) => entry == '1:1:1'), hasLength(2));
      expect(bridge.visit?.token, 2);
      expect(bridge.shown, isFalse);
      lifecycle.end(second);
      bridge.endVisit(second);
    });
  });
}
