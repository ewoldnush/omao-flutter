import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_output_binding.dart';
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

void main() {
  test('bridge.binding.stale-revocation.preserves-current', () {
    final target = DeviceSignalControlTarget(
      logicalDeviceId: 'a',
      connectionSessionId: 1,
    );
    DeviceOutputGrant makeGrant() => DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: target,
      owner: DeviceOutputOwner.story,
      output: _Output(),
    );
    final first = makeGrant();
    final second = makeGrant();
    final registry = UnityOutputBindingRegistry();
    expect(
      registry.install(
        binding: UnityOutputBinding(playbackGeneration: 1, grant: first),
        state: DeviceOutputControlState.granted(first, revision: 1),
      ),
      isTrue,
    );
    final before = registry.capture(10);
    expect(
      registry.install(
        binding: UnityOutputBinding(playbackGeneration: 2, grant: second),
        state: DeviceOutputControlState.granted(second, revision: 3),
      ),
      isTrue,
    );
    registry.observe(
      grant: first,
      state: DeviceOutputControlState.revoked(
        target,
        DeviceOutputRevocationReason.replaced,
        revision: 2,
      ),
    );
    expect(registry.capture(20).bindings.single.grant, same(second));
    expect(before.bindings.single.grant, same(first));
    registry.observe(
      grant: second,
      state: DeviceOutputControlState.revoked(
        target,
        DeviceOutputRevocationReason.connectionLost,
        revision: 4,
      ),
    );
    expect(registry.capture(30).bindings, isEmpty);
  });

  test('bridge.binding.unconfirmed-grant.is-rejected', () {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'a',
      connectionSessionId: 1,
    );
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: target,
      owner: DeviceOutputOwner.story,
      output: _Output(),
    );
    final registry = UnityOutputBindingRegistry();
    expect(
      registry.install(
        binding: UnityOutputBinding(playbackGeneration: 1, grant: grant),
        state: const DeviceOutputControlState.idle(target),
      ),
      isFalse,
    );
    expect(registry.capture(0).bindings, isEmpty);
  });
  test('bridge.binding.snapshot.retains-received-scope', () {
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: const DeviceSignalControlTarget(
        logicalDeviceId: 'a',
        connectionSessionId: 1,
      ),
      owner: DeviceOutputOwner.story,
      output: _Output(),
    );
    final binding = UnityOutputBinding(playbackGeneration: 2, grant: grant);
    final current = [binding];
    final snapshot = UnityOutputBindingSnapshot(
      dartReceivedAtMs: 50,
      bindings: current,
    );
    current.clear();
    expect(snapshot.bindings.single, same(binding));
    expect(snapshot.bindings.single.grant.id, same(grant.id));
    expect(snapshot.dartReceivedAtMs, 50);
    expect(() => snapshot.bindings.clear(), throwsUnsupportedError);
  });
}
