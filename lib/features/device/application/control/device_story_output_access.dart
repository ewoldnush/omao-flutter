import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/story_output_lease_binding.dart';
import '../../../../core/bluetooth/models/device_signal.dart';
import 'device_signal_control_registry.dart';

/// Device-owned Story output access for one explicitly resolved target.
///
/// Story uses this port instead of looking up a [DeviceControlDomain] or its
/// arbitrator directly. Device keeps the target/session-to-domain mapping and
/// all BLE ownership decisions in one place.
class DeviceStoryOutputAccess {
  DeviceStoryOutputAccess({
    required DeviceSignalControlRegistry controlRegistry,
    required BleSignalArbitrator fallbackArbitrator,
    required StoryOutputLeaseBinding fallbackLeaseBinding,
  }) : _controlRegistry = controlRegistry,
       _fallbackArbitrator = fallbackArbitrator,
       _fallbackLeaseBinding = fallbackLeaseBinding;

  final DeviceSignalControlRegistry _controlRegistry;
  final BleSignalArbitrator _fallbackArbitrator;
  final StoryOutputLeaseBinding _fallbackLeaseBinding;

  StoryOutputLeaseBinding leaseBindingFor(DeviceSignalControlTarget? target) =>
      target == null
          ? _fallbackLeaseBinding
          : _controlRegistry.domainOf(target)?.storyLeaseBinding ??
              _fallbackLeaseBinding;

  void prepare(DeviceSignalControlTarget? target) {
    _arbitratorForTarget(target).prepareForStorySession();
  }

  void submit(BleOutputLease lease, DeviceSignal signal) {
    final target = DeviceSignalControlTarget(
      logicalDeviceId: lease.logicalDeviceId,
      connectionSessionId: lease.connectionSessionId,
    );
    _arbitratorForTarget(
      target,
    ).submit(lease, signal, logicalDeviceId: lease.logicalDeviceId);
  }

  BleSignalArbitrator _arbitratorForTarget(DeviceSignalControlTarget? target) =>
      target == null
          ? _fallbackArbitrator
          : _controlRegistry.domainOf(target)?.arbitrator ??
              _fallbackArbitrator;
}
