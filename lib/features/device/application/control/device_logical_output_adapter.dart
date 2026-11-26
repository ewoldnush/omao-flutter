import 'dart:async';

import '../../../../core/bluetooth/ble_device_output_router.dart';
import '../../../../core/bluetooth/ble_output_dispatch.dart';
import '../../../../core/bluetooth/ble_output_stop_registry.dart';
import '../../../../core/bluetooth/models/ble_signal.dart';
import '../../../../core/bluetooth/models/device_signal.dart';
import '../../../../core/devices/models/device_channel.dart';
import 'device_control_actions.dart' hide DeviceSignalOutput;
import 'device_control_manager.dart';
import 'device_signal_output_port.dart';
import '../facts/device_profile_fact_catalog.dart';

/// Creates the private logical-output adapter for one ready exact target.
///
/// This belongs to Device composition only. The factory intentionally returns
/// null when Router no longer owns the exact session, so Manager never creates
/// a control slot for a stale target.
abstract interface class DeviceLogicalOutputAdapterFactory {
  DeviceLogicalOutputAdapter? create(BleDeviceOutputTarget target);
}

/// Private Profile-output boundary owned by one Manager target slot.
abstract interface class DeviceLogicalOutputAdapter {
  /// Device-domain capability derived from Router's confirmed Profile.
  Set<WaveformChannel> get supportedChannels;

  Future<DeviceOutputAdapterSubmissionResult> submit({
    required DeviceOutputDispatch dispatch,
    required DeviceOutputOwner owner,
  });

  Future<DeviceOutputAdapterSubmissionResult> submitIdle();

  /// Begins a stop and reports completion through the registry-owned ticket.
  ///
  /// The adapter must not retain or fabricate outcomes: an old adapter may
  /// report late, and the ticket makes that report harmless.
  void stop(DeviceOutputStopRequest request);
}

/// A single Manager-authorized physical dispatch of a logical frame.
///
/// The original [DeviceSignalFrame] is deliberately not passed through here:
/// its delay has already elapsed and a finite duration has already started
/// counting.  The adapter must use [frame]'s zero protocol delay and bounded
/// remaining duration, and must check [isStillCurrent] before every write it
/// performs (including a periodic refresh).
final class DeviceOutputDispatch {
  const DeviceOutputDispatch({
    required this.frame,
    required this.deadline,
    required this.frameGeneration,
    required this.isStillCurrent,
    required this.onOutputWriteFailed,
  });

  final DeviceSignalFrame frame;
  final Duration? deadline;
  final int frameGeneration;
  final bool Function() isStillCurrent;
  final void Function() onOutputWriteFailed;
}

final class DeviceOutputStopRequest {
  const DeviceOutputStopRequest({
    required this.reason,
    required this.ticket,
    required this.reportCompletion,
  });

  final DeviceOutputStopReason reason;
  final BleOutputStopTicket ticket;
  final void Function(BleOutputStopExecutionResult result) reportCompletion;
}

sealed class DeviceOutputAdapterSubmissionResult {
  const DeviceOutputAdapterSubmissionResult();
}

class DeviceOutputAdapterSubmitted extends DeviceOutputAdapterSubmissionResult {
  const DeviceOutputAdapterSubmitted();
}

class DeviceOutputAdapterTargetUnavailable
    extends DeviceOutputAdapterSubmissionResult {
  const DeviceOutputAdapterTargetUnavailable();
}

class DeviceOutputAdapterSafetyStopFailed
    extends DeviceOutputAdapterSubmissionResult {
  const DeviceOutputAdapterSafetyStopFailed();
}

class RouterDeviceLogicalOutputAdapterFactory
    implements DeviceLogicalOutputAdapterFactory {
  const RouterDeviceLogicalOutputAdapterFactory(this._router);

  final BleDeviceOutputRouter _router;

  @override
  DeviceLogicalOutputAdapter? create(BleDeviceOutputTarget target) {
    if (_router.availabilityOf(target) != DeviceOutputAvailability.ready) {
      return null;
    }
    final profileId = _router.confirmedProfileIdOf(target);
    final facts =
        profileId == null
            ? null
            : const DeviceProfileFactCatalog().resolveConfirmed(profileId);
    if (facts == null) return null;
    return _RouterDeviceLogicalOutputAdapter(
      _router,
      target,
      facts.capability.supportedChannels.toSet(),
    );
  }
}

class _RouterDeviceLogicalOutputAdapter implements DeviceLogicalOutputAdapter {
  const _RouterDeviceLogicalOutputAdapter(
    this._router,
    this._target,
    this.supportedChannels,
  );

  final BleDeviceOutputRouter _router;
  final BleDeviceOutputTarget _target;
  @override
  final Set<WaveformChannel> supportedChannels;

  @override
  Future<DeviceOutputAdapterSubmissionResult> submit({
    required DeviceOutputDispatch dispatch,
    required DeviceOutputOwner owner,
  }) async {
    if (!dispatch.isStillCurrent()) {
      return const DeviceOutputAdapterTargetUnavailable();
    }
    try {
      final accepted = _router.submit(
        _target,
        source: _signalSource(owner),
        signal: DeviceSignal(
          levels: <DeviceSignalOutput, int>{
            DeviceSignalOutput.swing: dispatch.frame.levelOf(
              WaveformChannel.swing,
            ),
            DeviceSignalOutput.vibration: dispatch.frame.levelOf(
              WaveformChannel.vibration,
            ),
          },
          durationMs: dispatch.frame.durationMs,
          delayMs: 0,
        ),
        dispatch: BleOutputDispatch(
          generation: dispatch.frameGeneration,
          isStillCurrent: dispatch.isStillCurrent,
          onWriteFailed: dispatch.onOutputWriteFailed,
        ),
      );
      return accepted
          ? const DeviceOutputAdapterSubmitted()
          : const DeviceOutputAdapterTargetUnavailable();
    } catch (_) {
      dispatch.onOutputWriteFailed();
      // The logical submission was already accepted by the Manager. The
      // callback is the authoritative asynchronous failure path; returning
      // accepted preserves that contract and avoids reclassifying a transport
      // write failure as target disappearance.
      return const DeviceOutputAdapterSubmitted();
    }
  }

  @override
  Future<DeviceOutputAdapterSubmissionResult> submitIdle() async {
    try {
      final stopped = await _router.stop(_target);
      return stopped
          ? const DeviceOutputAdapterSubmitted()
          : const DeviceOutputAdapterTargetUnavailable();
    } catch (_) {
      return const DeviceOutputAdapterTargetUnavailable();
    }
  }

  @override
  void stop(DeviceOutputStopRequest request) {
    unawaited(_stopAndReport(request));
  }

  Future<void> _stopAndReport(DeviceOutputStopRequest request) async {
    final result = await submitIdle();
    request.reportCompletion(switch (result) {
      DeviceOutputAdapterSubmitted() => BleOutputStopExecutionResult.stopped,
      DeviceOutputAdapterTargetUnavailable() =>
        BleOutputStopExecutionResult.targetUnavailable,
      DeviceOutputAdapterSafetyStopFailed() =>
        BleOutputStopExecutionResult.failed,
    });
  }
}

SignalSource _signalSource(DeviceOutputOwner owner) => switch (owner) {
  DeviceOutputOwner.preset => SignalSource.preset,
  DeviceOutputOwner.resonance => SignalSource.resonance,
  DeviceOutputOwner.story => SignalSource.story,
};
