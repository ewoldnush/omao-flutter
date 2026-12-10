import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/core/platform/unity_ingress_message.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/bridges/unity_device/unity_output_binding.dart';
import 'package:omao_app/bridges/unity_device/unity_device_observation.dart';
import 'package:omao_app/bridges/unity_device/device_preparation_coordinator.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';

class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

class _Clock implements UnityDeviceClock {
  @override
  int elapsedMilliseconds = 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bridge.ready.capability-change.invalidates-preparation', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    const identity = DevicePreparationIdentity(visit: visit, logicalDeviceId: 'a',
      connectionSessionId: 1, sequence: 1, deadlineMs: 10000);
    UnityDeviceCapabilitySnapshot facts(int version) => UnityDeviceCapabilitySnapshot(
      logicalDeviceId: 'a', connectionSessionId: 1, capabilityVersion: version,
      supportedChannels: const {WaveformChannel.swing},
    );
    bridge.beginVisit(visit);
    bridge.observeDeviceChanges([UnityDeviceObservation(
      logicalDeviceId: 'a', connectionSessionId: 1, capability: facts(1),
    )]);
    expect(bridge.isPreparationCurrent(identity, facts(1)), isTrue);
    bridge.observeDeviceChanges([UnityDeviceObservation(
      logicalDeviceId: 'a', connectionSessionId: 1, capability: facts(2),
    )]);
    expect(bridge.isPreparationCurrent(identity, facts(1)), isFalse);
    expect(bridge.isPreparationCurrent(identity, facts(2)), isTrue);
    bridge.endVisit(visit);
    expect(bridge.isPreparationCurrent(identity, facts(2)), isFalse);
  });

  test('bridge.device.provider-change.invalidates-old-session', () async {
    UnityDeviceObservation observation(int session) => UnityDeviceObservation(
      logicalDeviceId: 'a',
      connectionSessionId: session,
      capability: UnityDeviceCapabilitySnapshot(
        logicalDeviceId: 'a',
        connectionSessionId: session,
        capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.swing},
      ),
    );
    final source = StateProvider<List<UnityDeviceObservation>>(
      (ref) => [observation(1)],
    );
    final container = ProviderContainer(overrides: [
      unityDeviceObservationsProvider.overrideWith((ref) => ref.watch(source)),
    ]);
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider);
    lifecycle.beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    final visit = UnityDeviceVisit(sessionGeneration: lifecycle.generation, token: 1);
    bridge.beginVisit(visit);
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: const DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1),
      owner: DeviceOutputOwner.story,
      output: _Output(),
    );
    final binding = UnityOutputBinding(playbackGeneration: 1, grant: grant);
    expect(bridge.recordConfirmedBinding(
      visit: visit,
      binding: binding,
      state: DeviceOutputControlState.granted(grant, revision: 1),
    ), isTrue);
    container.read(source.notifier).state = [observation(2)];
    await container.pump();
    expect(bridge.isBindingCurrent(binding), isFalse);
  });

  test('bridge.device.session-change.invalidates-only-old-binding', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    UnityDeviceObservation observation(String id, int session, int version) =>
        UnityDeviceObservation(
          logicalDeviceId: id,
          connectionSessionId: session,
          capability: UnityDeviceCapabilitySnapshot(
            logicalDeviceId: id,
            connectionSessionId: session,
            capabilityVersion: version,
            supportedChannels: const {WaveformChannel.swing},
          ),
        );
    UnityOutputBinding binding(String id, int session) {
      final grant = DeviceOutputGrant.internal(
        id: DeviceOutputGrantId(),
        target: DeviceSignalControlTarget(logicalDeviceId: id, connectionSessionId: session),
        owner: DeviceOutputOwner.story,
        output: _Output(),
      );
      return UnityOutputBinding(playbackGeneration: 1, grant: grant);
    }
    bridge.beginVisit(visit);
    bridge.observeDeviceChanges([observation('a', 1, 1), observation('b', 1, 1)]);
    final first = binding('a', 1);
    final second = binding('b', 1);
    for (final item in [first, second]) {
      expect(bridge.recordConfirmedBinding(
        visit: visit,
        binding: item,
        state: DeviceOutputControlState.granted(item.grant, revision: 1),
      ), isTrue);
    }
    bridge.observeDeviceChanges([observation('a', 2, 1), observation('b', 1, 1)]);
    expect(bridge.isBindingCurrent(first), isFalse);
    expect(bridge.isBindingCurrent(second), isTrue);
    bridge.observeDeviceChanges([observation('a', 2, 1), observation('b', 1, 2)]);
    expect(bridge.isBindingCurrent(second), isFalse);
  });

  test('bridge.story-boundary.stale-visit.cannot-change-current', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider);
    lifecycle.beginSession('a');
    final StoryUnityDeviceBridge bridge = container.read(
      storyUnityDeviceBridgeProvider,
    );
    final first = UnityDeviceVisit(
      sessionGeneration: lifecycle.generation,
      token: 1,
    );
    final next = UnityDeviceVisit(
      sessionGeneration: lifecycle.generation,
      token: 2,
    );
    expect(bridge.beginVisit(first), isTrue);
    expect(bridge.beginVisit(next), isTrue);
    expect(bridge.confirmShown(first), isFalse);
    expect(bridge.nextStory(first), isFalse);
    expect(bridge.requestResync(first), isFalse);
    expect(bridge.endVisit(first), isFalse);
    expect(bridge.confirmShown(next), isTrue);
    expect(bridge.connected, isFalse);
    expect(bridge.playbackEnabled, isFalse);
    expect(bridge.endVisit(next), isTrue);
    expect(bridge.endVisit(next), isFalse);
    expect(container.read(unityDeviceBridgeProvider).visit, isNull);
  });

  test('bridge.operation.identity.invalidates-on-entry-and-exit', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    expect(bridge.beginVisit(visit), isTrue);
    final original = bridge.currentOperation!;
    expect(bridge.beginVisit(visit), isTrue);
    expect(bridge.isCurrentOperation(original), isTrue);
    expect(bridge.nextStory(visit), isTrue);
    expect(bridge.isCurrentOperation(original), isFalse);
    final next = bridge.currentOperation!;
    expect(bridge.isCurrentOperation(next), isTrue);
    expect(bridge.endVisit(visit), isTrue);
    expect(bridge.endVisit(visit), isFalse);
    expect(bridge.isCurrentOperation(next), isFalse);
  });

  test('bridge.reducer.events.apply-in-synchronous-order', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    bridge.beginVisit(visit);
    expect(bridge.bindHostVisit(visit: visit, hostVisitToken: 7), isTrue);
    bridge.receive(
      const UnityIngressMessage(
        message: UnityMessage(
          type: UnityToFlutterMessages.bluetoothSignalEnded,
        ),
        dartReceivedAtMs: 17,
        nativeEvidence: UnityNativeIngressEvidence(
          ingressSequence: 1,
          hostVisitToken: 7,
          gateGeneration: null,
          allowedAtIngress: false,
          closedSyncGeneration: null,
          relayedRevision: null,
        ),
      ),
    );
    expect(bridge.lastStopAtMs, 17);
    bridge.endVisit(visit);
    expect(bridge.lastStopAtMs, isNull);
    expect(bridge.confirmShown(visit), isFalse);
    expect(bridge.shown, isFalse);
  });

  test('bridge.ingress.closed-gate.stop-keeps-host-identity', () {
    final clock = _Clock();
    final bridge = UnityDeviceBridge(clock: clock);
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    bridge.beginVisit(visit);
    expect(bridge.bindHostVisit(visit: visit, hostVisitToken: 7), isTrue);
    UnityIngressMessage stop(int host, int at) => UnityIngressMessage(
      message: const UnityMessage(
        type: UnityToFlutterMessages.bluetoothSignalEnded,
      ),
      dartReceivedAtMs: at,
      nativeEvidence: UnityNativeIngressEvidence(
        ingressSequence: 1,
        hostVisitToken: host,
        gateGeneration: null,
        allowedAtIngress: false,
        closedSyncGeneration: null,
        relayedRevision: null,
      ),
    );
    bridge.receive(stop(7, 10));
    expect(bridge.lastStopAtMs, 10);
    bridge.receive(stop(6, 20));
    expect(bridge.lastStopAtMs, 10);
    bridge.endVisit(visit);
    bridge.receive(stop(7, 30));
    expect(bridge.lastStopAtMs, isNull);
  });

  test('bridge.ingress.idle-signals.do-not-require-start', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    bridge.beginVisit(visit);
    for (final message in [
      const UnityMessage(
        type: UnityToFlutterMessages.bluetoothSignal,
        data: {'swing': 0, 'vibration': 0},
      ),
      const UnityMessage(type: UnityToFlutterMessages.bluetoothSignalEnded),
      const UnityMessage(
        type: UnityToFlutterMessages.bluetoothToggle,
        data: {'enabled': false},
      ),
    ]) {
      bridge.receive(
        UnityIngressMessage(message: message, dartReceivedAtMs: 10),
      );
    }
    expect(bridge.rejectedStarts, 0);
    expect(bridge.invalidSignals, 0);
  });

  test('bridge.visit.terminated-session.cannot-reenter', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    expect(bridge.beginVisit(first), isTrue);
    bridge.onSessionSnapshot(
      const SessionSnapshot(status: SessionStatus.terminating, generation: 2),
    );
    const late = UnityDeviceVisit(sessionGeneration: 1, token: 2);
    expect(bridge.beginVisit(late), isFalse);
    expect(bridge.visit, isNull);
    const next = UnityDeviceVisit(sessionGeneration: 3, token: 3);
    expect(bridge.beginVisit(next), isTrue);
  });

  test('bridge.visit.delayed-entry.cannot-replace-current', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const old = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    const current = UnityDeviceVisit(sessionGeneration: 2, token: 2);
    expect(bridge.beginVisit(old), isTrue);
    expect(bridge.beginVisit(current), isTrue);
    expect(bridge.beginVisit(old), isFalse);
    expect(bridge.visit, same(current));
    expect(bridge.endVisit(current), isTrue);
    expect(bridge.beginVisit(current), isFalse);
    expect(bridge.visit, isNull);
    const next = UnityDeviceVisit(sessionGeneration: 2, token: 3);
    expect(bridge.beginVisit(next), isTrue);
    expect(bridge.visit, same(next));
  });

  test('bridge.lifecycle.session-termination.closes-matching-visit', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider);
    lifecycle.beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    final visit = UnityDeviceVisit(
      sessionGeneration: lifecycle.generation,
      token: 1,
    );
    bridge.beginVisit(visit);
    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    expect(bridge.visit, isNull);
    lifecycle.completeTermination(termination);
    lifecycle.beginSession('b');
    final next = UnityDeviceVisit(
      sessionGeneration: lifecycle.generation,
      token: 2,
    );
    bridge.beginVisit(next);
    bridge.onSessionSnapshot(
      SessionSnapshot(
        status: SessionStatus.terminating,
        generation: termination.generation,
      ),
    );
    expect(bridge.visit, same(next));
  });

  test('bridge.lifecycle.data-rebuild.preserves-visit-and-clock', () {
    final storage = StateProvider<int>((ref) => 0);
    final dataService = Provider<UnityDeviceBridge>((ref) {
      ref.watch(storage);
      return ref.read(unityDeviceBridgeProvider);
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(sessionLifecycleProvider).beginSession('a');
    final bridge = container.read(dataService);
    final clock = bridge.clock;
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    bridge.beginVisit(visit);
    final deadline = bridge.startupDeadlineMs;
    container.read(storage.notifier).state++;
    final rebuilt = container.read(dataService);
    expect(rebuilt, same(bridge));
    expect(rebuilt.clock, same(clock));
    expect(rebuilt.visit, same(visit));
    expect(rebuilt.startupDeadlineMs, deadline);
  });
  test('bridge.visit.late-provider.rejects-old-session', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider);
    lifecycle.beginSession('a');
    final oldGeneration = lifecycle.generation;
    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    lifecycle.completeTermination(termination);
    lifecycle.beginSession('b');
    final bridge = container.read(unityDeviceBridgeProvider);
    expect(
      bridge.beginVisit(
        UnityDeviceVisit(sessionGeneration: oldGeneration, token: 1),
      ),
      isFalse,
    );
    expect(bridge.visit, isNull);
    expect(
      bridge.beginVisit(
        UnityDeviceVisit(sessionGeneration: lifecycle.generation, token: 2),
      ),
      isTrue,
    );
  });
  test('bridge.visit.session-replacement.closes-old-visit', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final lifecycle = container.read(sessionLifecycleProvider);
    lifecycle.beginSession('a');
    final bridge = container.read(unityDeviceBridgeProvider);
    final old = UnityDeviceVisit(
      sessionGeneration: lifecycle.generation,
      token: 1,
    );
    expect(bridge.beginVisit(old), isTrue);
    lifecycle.beginSession('b');
    expect(bridge.visit, isNull);
    expect(bridge.beginVisit(old), isFalse);
    expect(
      bridge.beginVisit(
        UnityDeviceVisit(sessionGeneration: lifecycle.generation, token: 2),
      ),
      isTrue,
    );
  });
  test('bridge.binding.old-visit.cannot-install', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const old = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    const current = UnityDeviceVisit(sessionGeneration: 2, token: 2);
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: const DeviceSignalControlTarget(
        logicalDeviceId: 'a',
        connectionSessionId: 1,
      ),
      owner: DeviceOutputOwner.story,
      output: _Output(),
    );
    final binding = UnityOutputBinding(playbackGeneration: 1, grant: grant);
    final state = DeviceOutputControlState.granted(grant, revision: 1);
    bridge.beginVisit(old);
    bridge.beginVisit(current);
    expect(
      bridge.recordConfirmedBinding(visit: old, binding: binding, state: state),
      isFalse,
    );
    expect(
      bridge.recordConfirmedBinding(
        visit: current,
        binding: binding,
        state: state,
      ),
      isTrue,
    );
    expect(bridge.connected, isFalse);
    bridge.endVisit(current);
    expect(
      bridge.recordConfirmedBinding(
        visit: current,
        binding: binding,
        state: state,
      ),
      isFalse,
    );
  });
  test('bridge.ingress.missing-evidence.rejects-start', () {
    final clock = _Clock()..elapsedMilliseconds = 25;
    final bridge = UnityDeviceBridge(clock: clock);
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    bridge.beginVisit(visit);
    expect(bridge.startupDeadlineMs, 30025);
    bridge.receive(
      const UnityIngressMessage(
        message: UnityMessage(
          type: UnityToFlutterMessages.bluetoothSignal,
          data: {'vibration': 20},
        ),
        dartReceivedAtMs: 25,
      ),
    );
    expect(bridge.rejectedStarts, 1);
    expect(bridge.connected, isFalse);
    expect(bridge.playbackEnabled, isFalse);
  });

  test('bridge.visit.operations.check-identity', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    const stale = UnityDeviceVisit(sessionGeneration: 1, token: 2);
    bridge.beginVisit(visit);
    expect(bridge.confirmShown(stale), isFalse);
    expect(bridge.confirmShown(visit), isTrue);
    expect(bridge.nextStory(visit), isTrue);
    expect(bridge.requestResync(visit), isTrue);
    expect(bridge.endVisit(visit), isTrue);
    expect(bridge.confirmShown(visit), isFalse);
  });
  test('bridge.visit.stale-exit.preserves-current', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const old = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    const current = UnityDeviceVisit(sessionGeneration: 2, token: 2);
    bridge.beginVisit(old);
    bridge.beginVisit(current);
    expect(bridge.endVisit(old), isFalse);
    expect(bridge.visit, same(current));
    expect(bridge.endVisit(current), isTrue);
  });

  test('bridge.visit.duplicate-entry.is-idempotent', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    bridge.beginVisit(visit);
    bridge.beginVisit(visit);
    expect(bridge.entryGeneration, 1);
  });
}
