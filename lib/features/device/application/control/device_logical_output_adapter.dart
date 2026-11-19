import '../../../../core/bluetooth/ble_device_output_router.dart';
import '../../../../core/bluetooth/models/ble_signal.dart';
import '../../../../core/bluetooth/models/device_signal.dart';
import '../../../../core/devices/models/device_channel.dart';
import 'device_control_actions.dart' hide DeviceSignalOutput;
import 'device_control_manager.dart';
import 'device_signal_control_registry.dart';
import 'device_signal_output_port.dart';
import '../facts/device_profile_fact_catalog.dart';

/// Creates the private logical-output adapter for one ready exact target.
///
/// This belongs to Device composition only. The factory intentionally returns
/// null when Router no longer owns the exact session, so Manager never creates
/// a control slot for a stale target.
abstract interface class DeviceLogicalOutputAdapterFactory {
  DeviceLogicalOutputAdapter? create(DeviceSignalControlTarget target);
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

  Future<DeviceOutputStopResult> stop({required DeviceOutputStopReason reason});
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
  DeviceLogicalOutputAdapter? create(DeviceSignalControlTarget target) {
    final routerTarget = _routerTarget(target);
    if (_router.availabilityOf(routerTarget) !=
        DeviceOutputAvailability.ready) {
      return null;
    }
    final profileId = _router.confirmedProfileIdOf(routerTarget);
    final facts = profileId == null
        ? null
        : const DeviceProfileFactCatalog().resolveConfirmed(profileId);
    if (facts == null) return null;
    return _RouterDeviceLogicalOutputAdapter(
      _router,
      routerTarget,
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
  Future<DeviceOutputStopResult> stop({
    required DeviceOutputStopReason reason,
  }) async => switch (await submitIdle()) {
    DeviceOutputAdapterSubmitted() => const DeviceOutputStopSucceeded(),
    DeviceOutputAdapterTargetUnavailable() =>
      const DeviceOutputStopAdapterFailed(),
    DeviceOutputAdapterSafetyStopFailed() =>
      const DeviceOutputStopAdapterFailed(),
  };
}

BleDeviceOutputTarget _routerTarget(DeviceSignalControlTarget target) =>
    BleDeviceOutputTarget(
      logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId,
    );

SignalSource _signalSource(DeviceOutputOwner owner) => switch (owner) {
  DeviceOutputOwner.preset => SignalSource.preset,
  DeviceOutputOwner.resonance => SignalSource.resonance,
  DeviceOutputOwner.story => SignalSource.story,
};
