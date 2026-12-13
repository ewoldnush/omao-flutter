import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/story_unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'package:omao_app/core/platform/native_bridge.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_entry_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_scene_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_scene_fault_coordinator.dart';

final class _Clock implements UnityDeviceClock {
  @override
  int get elapsedMilliseconds => 0;
}

final class _Native extends NativeBridge {
  int queries = 0;
  Completer<UnityHostAdmissionEvidence>? pending;
  @override
  Future<UnityHostAdmissionEvidence> queryUnityHostAdmission() async {
    queries++;
    if (pending != null) return pending!.future;
    return const UnityHostAdmissionEvidence(nativeIncarnation: 'registry', admissionRevision: 1);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('story.scene.fault-return.waits-for-exact-ended-and-free-registration', () async {
    final sessions = SessionLifecycle()..beginSession('user');
    final entries = StoryEntryCoordinator(sessions: sessions, nowMs: () => 0);
    const target = StoryEntryTarget(characterId: 'role', sceneId: 'scene', storyId: 'story');
    final attempt = entries.begin(target)!;
    entries.acceptGate(attempt);
    final bridge = UnityDeviceBridge(clock: _Clock());
    final communication = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => 0,
      submit: (message) async => UnityHostSubmissionResult(hostVisitToken: message.hostVisitToken,
        availabilityRevision: message.availabilityRevision, attemptId: message.attemptId,
        status: UnityHostSubmissionStatus.queued));
    final terminal = Completer<UnityHostTerminalResult>();
    var finishes = 0;
    final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
      handshake: (entry) async => UnityHostHandshake(entryOperationId: entry, hostVisitToken: 7, canRelay: false),
      handshakeAdmitted: (entry, _) async => UnityHostHandshake(entryOperationId: entry,
        hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0),
      show: (_) async {}, cancel: (_) async {},
      finish: (_, {required notifyUnity, required reason}) {
        finishes++;
        expect(reason, 'sceneChangeFailed');
        return terminal.future;
      });
    final registration = Completer<bool>();
    var calls = 0;
    final scenes = StorySceneCoordinator(advance: (_, __) { calls++; return registration.future; });
    host.setHandshakeObserver((visit, entry) => scenes.bindHost(
      (sessionGeneration: visit.sessionGeneration, visitToken: visit.token), entry));
    final leases = StoryControlLeaseCoordinator(sessionLifecycle: sessions,
      reserveTerminal: host.reserveTerminal, terminalBusy: () => host.terminalBusy,
      onLeaseRegisteredWithAdmission: (lease, admission) {
        final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
        bridge.beginVisit(visit);
        expect(host.begin(visit, admission: admission), isTrue);
      }, onLeaseReleasedWithReason: (lease, reason) {
        final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
        scenes.endVisit((sessionGeneration: lease.sessionGeneration, visitToken: lease.token));
        bridge.endVisit(visit);
        host.end(visit, reason: reason);
      }, enterStoryControl: () {}, exitStoryControl: () {});
    final bindings = StoryDataBindingRegistry();
    final native = _Native();
    final faults = StorySceneFaultCoordinator(scenes: scenes, leases: leases, entries: entries,
      host: host, native: native, sessions: sessions, bindings: bindings);
    final lease = (await leases.acquire(admission: const UnityHostAdmissionEvidence(
      nativeIncarnation: 'registry', admissionRevision: 1)))!;
    await Future<void>.delayed(Duration.zero);
    final visit = (sessionGeneration: lease.sessionGeneration, visitToken: lease.token);
    scenes.accept(visit: visit, target: target, requestKey: 'b', isValid: () => true, entryCompleted: true);
    final failed = scenes.accept(visit: visit, target: target, requestKey: 'c',
      isValid: () => true, entryCompleted: true);
    expect(failed.failure, StorySceneFailure.registrationBusy);
    expect(leases.currentLease, isNull);
    expect(finishes, 1);
    expect(calls, 1);
    expect(faults.errorVisible, isFalse);
    terminal.complete(const UnityHostTerminalResult(notification: 'unknown', hostState: 'returning'));
    await Future<void>.delayed(Duration.zero);
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostEnded',
      'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'nativeIncarnation': 'old'}));
    expect(faults.errorVisible, isFalse);
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostEnded',
      'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'nativeIncarnation': 'registry'}));
    expect(faults.canPresentError, isTrue);
    expect(faults.errorVisible, isFalse);
    faults.markPresented(faults.fault!);
    expect(faults.errorVisible, isTrue);
    expect(faults.canRetry, isFalse);
    registration.complete(true);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(faults.canRetry, isTrue);
    expect(native.queries, 1);
    expect(calls, 1);
    final oldFault = faults.fault!;
    expect(faults.beginRetry(oldFault), isTrue);
    expect(faults.beginRetry(oldFault), isFalse);
    native.pending = Completer<UnityHostAdmissionEvidence>();
    faults.cancelRetry();
    expect(native.queries, 2);
    final termination = sessions.beginTermination(SessionTerminationReason.accountSwitch);
    sessions.completeTermination(termination);
    sessions.beginSession('other-user');
    expect(faults.fault, isNull);
    expect(faults.beginRetry(oldFault), isFalse);
    native.pending!.complete(const UnityHostAdmissionEvidence(nativeIncarnation: 'registry', admissionRevision: 2));
    await Future<void>.delayed(Duration.zero);
    expect(faults.fault, isNull);
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostEnded',
      'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'nativeIncarnation': 'registry'}));
    expect(faults.fault, isNull);
    faults.dispose(); host.dispose(); communication.dispose(); bridge.dispose();
    scenes.dispose(); bindings.dispose(); await leases.dispose(); await entries.dispose(); sessions.dispose();
  });
}
