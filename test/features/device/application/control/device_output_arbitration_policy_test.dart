import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_output_arbitration_policy.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

void main() {
  const policy = DeviceOutputArbitrationPolicy();
  const target = DeviceSignalControlTarget(
    logicalDeviceId: 'device',
    connectionSessionId: 1,
  );

  DeviceOutputArbitrationInput input({
    DeviceOutputControlState? state,
    bool cleanupPending = false,
    required DeviceOutputOwner requested,
  }) => DeviceOutputArbitrationInput(
    controlState: state ?? const DeviceOutputControlState.idle(target),
    cleanupPending: cleanupPending,
    requestedOwner: requested,
  );

  test('unowned output grants without revocation', () {
    expect(
      policy.decide(input(requested: DeviceOutputOwner.story)),
      isA<GrantOutput>().having(
        (it) => it.revokeActiveOwner,
        'revoke',
        isFalse,
      ),
    );
  });

  test('story excludes interactive owners', () {
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: target,
      owner: DeviceOutputOwner.story,
      output: _Output(),
    );
    expect(
      policy.decide(
        input(
          state: DeviceOutputControlState.granted(grant),
          requested: DeviceOutputOwner.preset,
        ),
      ),
      isA<RejectOutput>().having(
        (it) => it.reason,
        'reason',
        DeviceOutputRejectionReason.policyRejected,
      ),
    );
  });

  test(
    'failure, unavailable and cleanup states are rejected deterministically',
    () {
      expect(
        policy.decide(
          input(
            state: const DeviceOutputControlState.revoked(
              target,
              DeviceOutputRevocationReason.safetyStopFailed,
            ),
            requested: DeviceOutputOwner.preset,
          ),
        ),
        isA<RejectOutput>().having(
          (it) => it.reason,
          'reason',
          DeviceOutputRejectionReason.safetyStopFailed,
        ),
      );
      expect(
        policy.decide(
          input(
            state: const DeviceOutputControlState.unavailable(target),
            requested: DeviceOutputOwner.preset,
          ),
        ),
        isA<RejectOutput>(),
      );
      expect(
        policy.decide(
          input(cleanupPending: true, requested: DeviceOutputOwner.preset),
        ),
        isA<RejectOutput>().having(
          (it) => it.reason,
          'reason',
          DeviceOutputRejectionReason.policyRejected,
        ),
      );
    },
  );

  test('product-conflict-fence-rejects-with-target-unavailable', () {
    expect(
      policy.decide(
        input(
          state: const DeviceOutputControlState.revoked(
            target,
            DeviceOutputRevocationReason.productConflict,
          ),
          requested: DeviceOutputOwner.preset,
        ),
      ),
      isA<RejectOutput>().having(
        (it) => it.reason,
        'reason',
        DeviceOutputRejectionReason.targetUnavailable,
      ),
    );
  });
}

class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}
