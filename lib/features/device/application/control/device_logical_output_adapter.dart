import 'dart:async';

import '../../../../core/bluetooth/ble_device_output_router.dart';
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
    required DeviceSignalFrame frame,
    required DeviceOutputOwner owner,
  });

  Future<DeviceOutputAdapterSubmissionResult> submitIdle();

  /// Begins a stop and reports completion through the registry-owned ticket.
  ///
  /// The adapter must not retain or fabricate outcomes: an old adapter may
  /// report late, and the ticket makes that report harmless.
  void stop(DeviceOutputStopRequest request);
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
    required DeviceSignalFrame frame,
    required DeviceOutputOwner owner,
  }) async {
    try {
      final accepted = _router.submit(
        _target,
        source: _signalSource(owner),
        signal: DeviceSignal(
          levels: <DeviceSignalOutput, int>{
            DeviceSignalOutput.swing: frame.levelOf(WaveformChannel.swing),
            DeviceSignalOutput.vibration: frame.levelOf(
              WaveformChannel.vibration,
            ),
          },
          durationMs: frame.durationMs,
          delayMs: frame.delayMs,
        ),
      );
      return accepted
          ? const DeviceOutputAdapterSubmitted()
          : const DeviceOutputAdapterTargetUnavailable();
    } catch (_) {
      return const DeviceOutputAdapterTargetUnavailable();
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
