import 'device_control_actions.dart';

/// Pure owner-handoff rules for one exact Device output target.
class DeviceOutputArbitrationPolicy {
  const DeviceOutputArbitrationPolicy();

  DeviceOutputArbitrationDecision decide(DeviceOutputArbitrationInput input) {
    if (input.cleanupPending ||
        input.controlState.status == DeviceOutputControlStatus.transitioning) {
      return const RejectOutput(DeviceOutputRejectionReason.policyRejected);
    }
    if (input.controlState.status == DeviceOutputControlStatus.unavailable) {
      return const RejectOutput(DeviceOutputRejectionReason.targetUnavailable);
    }
    if (input.controlState.status == DeviceOutputControlStatus.revoked) {
      return switch (input.controlState.revocationReason) {
        DeviceOutputRevocationReason.safetyStopFailed => const RejectOutput(
          DeviceOutputRejectionReason.safetyStopFailed,
        ),
        DeviceOutputRevocationReason.connectionLost ||
        DeviceOutputRevocationReason.sessionReplaced ||
        DeviceOutputRevocationReason.productConflict ||
        DeviceOutputRevocationReason.targetUnavailable => const RejectOutput(
          DeviceOutputRejectionReason.targetUnavailable,
        ),
        _ => const GrantOutput(revokeActiveOwner: false),
      };
    }
    final activeOwner = input.controlState.activeOwner;
    if (activeOwner == null) {
      return const GrantOutput(revokeActiveOwner: false);
    }
    if (activeOwner == DeviceOutputOwner.story &&
        input.requestedOwner != DeviceOutputOwner.story) {
      return const RejectOutput(DeviceOutputRejectionReason.policyRejected);
    }
    return const GrantOutput(revokeActiveOwner: true);
  }
}

class DeviceOutputArbitrationInput {
  const DeviceOutputArbitrationInput({
    required this.controlState,
    required this.cleanupPending,
    required this.requestedOwner,
  });

  final DeviceOutputControlState controlState;
  final bool cleanupPending;
  final DeviceOutputOwner requestedOwner;
}

sealed class DeviceOutputArbitrationDecision {
  const DeviceOutputArbitrationDecision();
}

class GrantOutput extends DeviceOutputArbitrationDecision {
  const GrantOutput({required this.revokeActiveOwner});

  final bool revokeActiveOwner;
}

class RejectOutput extends DeviceOutputArbitrationDecision {
  const RejectOutput(this.reason);

  final DeviceOutputRejectionReason reason;
}
