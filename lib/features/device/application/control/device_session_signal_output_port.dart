import 'dart:async';

import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/models/device_signal.dart';
import 'device_signal_control_registry.dart';
import 'device_signal_output_port.dart';

/// Device-owned output port for one exact logical-device connection session.
///
/// It keeps BLE leases private while giving feature producers an opaque handle
/// that becomes unusable as soon as the Device control coordinator revokes it.
class DeviceSessionSignalOutputPort implements DeviceSignalOutputPort {
  DeviceSessionSignalOutputPort({
    required this.target,
    required BleSignalArbitrator arbitrator,
  }) : _arbitrator = arbitrator;

  static final presetProducer = DeviceOutputProducerId('controller-preset');
  static final resonanceProducer = DeviceOutputProducerId('resonance');
  static final storyProducer = DeviceOutputProducerId('story');

  @override
  final DeviceSignalControlTarget target;
  final BleSignalArbitrator _arbitrator;
  final Map<DeviceOutputProducerId, BleOutputLease> _leases = {};

  /// Called only by the Device control coordinator after arbitration changes.
  void bindLease(DeviceOutputProducerId producer, BleOutputLease? lease) {
    if (lease == null) {
      _leases.remove(producer);
      return;
    }
    if (lease.logicalDeviceId != target.logicalDeviceId ||
        lease.connectionSessionId != target.connectionSessionId) {
      throw ArgumentError.value(
        lease,
        'lease',
        'Output lease does not belong to ${target.key}.',
      );
    }
    _leases[producer] = lease;
  }

  @override
  DeviceOutputHandle? handleFor(DeviceOutputProducerId producer) {
    if (!_leases.containsKey(producer)) return null;
    return DeviceOutputHandle(
      producer: producer,
      logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId,
    );
  }

  @override
  Future<DeviceOutputSubmissionResult> submit({
    required DeviceOutputHandle handle,
    required DeviceSignalFrame frame,
  }) => _submit(handle: handle, frame: frame, allowIdleFrame: false);

  Future<DeviceOutputSubmissionResult> _submit({
    required DeviceOutputHandle handle,
    required DeviceSignalFrame frame,
    required bool allowIdleFrame,
  }) async {
    final rejection = _validateHandle(handle);
    if (rejection != null) return rejection;
    if (!_isValidFrame(frame, allowIdleFrame: allowIdleFrame)) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.invalidFrame,
      );
    }
    final lease = _leases[handle.producer]!;
    final result = _arbitrator.submit(
      lease,
      DeviceSignal(
        levels: {
          for (final entry in frame.levels.entries)
            DeviceSignalOutput.values.byName(entry.key.name): entry.value,
        },
        durationMs: frame.durationMs,
        delayMs: frame.delayMs,
      ),
      logicalDeviceId: target.logicalDeviceId,
    );
    return switch (result) {
      BleOutputSubmitAccepted() || BleOutputSubmitBuffered() =>
        const DeviceOutputSubmissionResult.accepted(),
      BleOutputSubmitRejected(:final reason) =>
        DeviceOutputSubmissionResult.rejected(
          _statusFor(reason),
          reason: reason.name,
        ),
    };
  }

  @override
  Future<DeviceOutputSubmissionResult> stop({
    required DeviceOutputHandle handle,
  }) => _submit(
    handle: handle,
    frame: DeviceSignalFrame(levels: const {}),
    allowIdleFrame: true,
  );

  void stopProducer(DeviceOutputProducerId producer) {
    final handle = handleFor(producer);
    if (handle == null) return;
    unawaited(stop(handle: handle));
  }

  void dispose() {
    for (final producer in _leases.keys.toList()) {
      stopProducer(producer);
    }
    _leases.clear();
  }

  DeviceOutputSubmissionResult? _validateHandle(DeviceOutputHandle handle) {
    if (!handle.isValid ||
        handle.logicalDeviceId != target.logicalDeviceId ||
        handle.connectionSessionId != target.connectionSessionId) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.staleHandle,
      );
    }
    if (!_leases.containsKey(handle.producer)) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    return null;
  }

  DeviceOutputSubmissionStatus _statusFor(BleOutputSubmitRejection reason) =>
      switch (reason) {
        BleOutputSubmitRejection.leaseInvalid =>
          DeviceOutputSubmissionStatus.notAuthorized,
        BleOutputSubmitRejection.sessionNotReady ||
        BleOutputSubmitRejection.sessionOutputInactive =>
          DeviceOutputSubmissionStatus.targetUnavailable,
        _ => DeviceOutputSubmissionStatus.staleHandle,
      };

  bool _isValidFrame(DeviceSignalFrame frame, {required bool allowIdleFrame}) =>
      (allowIdleFrame || frame.levels.isNotEmpty) &&
      frame.levels.values.every((level) => level >= 0 && level <= 100) &&
      (frame.durationMs == null || frame.durationMs! > 0) &&
      (frame.delayMs == null || frame.delayMs! >= 0);
}
