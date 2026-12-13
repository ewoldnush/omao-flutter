import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';

final class _Clock implements UnityDeviceClock {
  _Clock(this.read);
  final int Function() read;
  @override
  int get elapsedMilliseconds => read();
}

void main() {
  test('bridge.terminal.failed-request.releases-only-platform-slot', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(
        clock: _Clock(() => time.elapsed.inMilliseconds),
      );
      final communication = UnityCommunicationCoordinator(
        bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future,
      );
      final host = UnityHostVisitLifecycle(
        bridge: bridge,
        communication: communication,
        handshake:
            (id) async => UnityHostHandshake(
              entryOperationId: id,
              hostVisitToken: 3,
              canRelay: false,
            ),
        show: (_) async {},
        cancel: (_) async {},
        finish:
            (id, {required notifyUnity, required reason}) async =>
                throw StateError('unavailable'),
      );
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      expect(host.begin(visit), isTrue);
      time.flushMicrotasks();
      host.end(visit);
      bridge.endVisit(visit);
      time.flushMicrotasks();
      expect(host.terminalRequestPending, isFalse);
      expect(host.lastTerminalResult?.hostState, 'unknown');
      expect(host.reserveTerminal(), isTrue);
      host.releaseUnusedTerminal();
      host.dispose();
      communication.dispose();
    });
  });

  test('bridge.terminal.route-exit.notifies-only-once-after-presentation', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(
        clock: _Clock(() => time.elapsed.inMilliseconds),
      );
      final communication = UnityCommunicationCoordinator(
        bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future,
      );
      final requests = <(String, bool)>[];
      final host = UnityHostVisitLifecycle(
        bridge: bridge,
        communication: communication,
        handshake:
            (id) async => UnityHostHandshake(
              entryOperationId: id,
              hostVisitToken: 3,
              canRelay: false,
              hostPresented: true,
              hostStateRevision: 1,
            ),
        show: (_) async {},
        cancel: (_) async {},
        finish: (id, {required notifyUnity, required reason}) async {
          requests.add((id, notifyUnity));
          return const UnityHostTerminalResult(
            notification: 'relayed',
            hostState: 'returning',
          );
        },
      );
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      expect(host.begin(visit), isTrue);
      time.flushMicrotasks();
      expect(bridge.shown, isTrue);
      expect(host.end(visit, reason: 'flutter-story-route-exit'), isTrue);
      expect(host.end(visit, reason: 'unity-request-exit'), isFalse);
      time.flushMicrotasks();
      expect(requests, [('1:1:1', true)]);
      expect(host.lastTerminalResult?.notification, 'relayed');
      expect(host.lastTerminalResult?.hostState, 'returning');
      expect(host.terminalRequestPending, isFalse);
      bridge.endVisit(visit);
      host.dispose();
      communication.dispose();
    });
  });

  test('bridge.terminal.pending.blocks-next-reservation-until-settled', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(
        clock: _Clock(() => time.elapsed.inMilliseconds),
      );
      final communication = UnityCommunicationCoordinator(
        bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future,
      );
      final terminal = Completer<UnityHostTerminalResult>();
      final calls = <String>[];
      final slot = UnityTerminalSlot();
      UnityHostVisitLifecycle create() => UnityHostVisitLifecycle(
        bridge: bridge,
        communication: communication,
        terminalSlot: slot,
        handshake:
            (id) async => UnityHostHandshake(
              entryOperationId: id,
              hostVisitToken: 7,
              canRelay: false,
            ),
        show: (_) async {},
        cancel: (_) async {},
        finish: (id, {required notifyUnity, required reason}) {
          calls.add('$id:$notifyUnity');
          return terminal.future;
        },
      );
      final host = create();
      const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      expect(host.reserveTerminal(), isTrue);
      expect(host.reserveTerminal(), isFalse);
      bridge.beginVisit(first);
      expect(host.begin(first), isTrue);
      time.flushMicrotasks();
      expect(host.end(first, reason: 'flutter-story-route-exit'), isTrue);
      bridge.endVisit(first);
      final replacement = create();
      expect(replacement.reserveTerminal(), isFalse);
      time.elapse(const Duration(seconds: 2));
      expect(replacement.reserveTerminal(), isFalse);
      expect(host.terminalRequestPending, isTrue);
      expect(host.lastTerminalResult?.hostState, 'unknown');
      expect(calls, ['1:1:1:false']); // Never shown: no exitScene.
      terminal.complete(
        const UnityHostTerminalResult(
          notification: 'skipped',
          hostState: 'returning',
        ),
      );
      time.flushMicrotasks();
      expect(host.terminalRequestPending, isFalse);
      expect(host.lastTerminalResult?.hostState, 'returning');
      expect(replacement.reserveTerminal(), isTrue);
      host.dispose();
      expect(replacement.reserveTerminal(), isFalse);
      replacement.releaseUnusedTerminal();
      replacement.dispose();
      communication.dispose();
    });
  });

  test('bridge.terminal.late-failure.never-replays-rejected-entries', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(
        clock: _Clock(() => time.elapsed.inMilliseconds),
      );
      final communication = UnityCommunicationCoordinator(
        bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future,
      );
      final pending = Completer<UnityHostTerminalResult>();
      var beginCalls = 0;
      var finishCalls = 0;
      final host = UnityHostVisitLifecycle(
        bridge: bridge,
        communication: communication,
        handshake: (entry) async {
          beginCalls++;
          return UnityHostHandshake(
            entryOperationId: entry,
            hostVisitToken: 1,
            canRelay: false,
          );
        },
        show: (_) async {},
        cancel: (_) async {},
        finish: (_, {required notifyUnity, required reason}) {
          finishCalls++;
          return pending.future;
        },
      );
      const old = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(old);
      expect(host.begin(old), isTrue);
      time.flushMicrotasks();
      host.end(old);
      bridge.endVisit(old);
      time.elapse(const Duration(seconds: 2));
      for (var i = 0; i < 100; i++) {
        expect(host.reserveTerminal(), isFalse);
      }
      expect(finishCalls, 1);
      expect(beginCalls, 1);
      pending.completeError(StateError('late platform failure'));
      time.flushMicrotasks();
      expect(host.lastTerminalResult?.hostState, 'unknown');
      expect(host.terminalRequestPending, isFalse);
      expect(beginCalls, 1);
      expect(host.reserveTerminal(), isTrue);
      host.releaseUnusedTerminal();
      host.dispose();
      communication.dispose();
    });
  });
}
