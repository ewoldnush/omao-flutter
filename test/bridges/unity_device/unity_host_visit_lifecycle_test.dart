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
