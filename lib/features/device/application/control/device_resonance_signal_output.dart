import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/models/device_signal.dart';

/// A normalized resonance frame expressed in Device business channels.
class DeviceResonanceSignal {
  const DeviceResonanceSignal({required this.swing, required this.vibration});

  final int swing;
  final int vibration;
}

/// Target-scoped output capability granted to the resonance producer.
///
/// Resonance cannot select a device or retain a BLE lease through this API.
/// Binding and revocation are performed by [SignalControlCoordinator].
abstract interface class DeviceResonanceSignalOutput {
  bool submit(DeviceResonanceSignal signal);

  bool submitIdle();
}

/// BLE adapter for one Device control domain.
///
/// This is the only layer that translates a resonance business signal to a
/// Core BLE signal and touches a [BleOutputLease].
class DeviceResonanceSignalOutputAdapter
    implements DeviceResonanceSignalOutput {
  DeviceResonanceSignalOutputAdapter(this._arbitrator);

  final BleSignalArbitrator _arbitrator;
  BleOutputLease? _lease;

  void bindLease(BleOutputLease? lease) => _lease = lease;

  @override
  bool submit(DeviceResonanceSignal signal) {
    final lease = _lease;
    if (lease == null) return false;
    final result = _arbitrator.submit(
      lease,
      DeviceSignal(
        levels: {
          DeviceSignalOutput.swing: signal.swing.clamp(0, 100),
          DeviceSignalOutput.vibration: signal.vibration.clamp(0, 100),
        },
      ),
      logicalDeviceId: lease.logicalDeviceId,
    );
    return result is! BleOutputSubmitRejected;
  }

  @override
  bool submitIdle() {
    final lease = _lease;
    if (lease == null) return false;
    final result = _arbitrator.submit(
      lease,
      DeviceSignal(levels: const {}),
      logicalDeviceId: lease.logicalDeviceId,
    );
    return result is! BleOutputSubmitRejected;
  }
}
