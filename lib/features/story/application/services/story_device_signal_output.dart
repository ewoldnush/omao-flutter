import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_control_target.dart';
import '../../../device/application/control/device_output_contract.dart';

/// Story-owned façade over the output grant currently held for a Unity visit.
/// Its composition installs grants issued by [DeviceControlActions]; Story
/// never sees a BLE port, lease, or target resolver.
class StoryDeviceSignalOutput implements DeviceSignalOutput {
  DeviceOutputGrant? _grant;

  DeviceSignalControlTarget? get target => _grant?.target;
  bool get isGranted => _grant != null;

  void activate(DeviceOutputGrant grant) => _grant = grant;

  Future<void> deactivate() async {
    final grant = _grant;
    _grant = null;
    if (grant != null) await grant.output.submitIdle();
  }

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) =>
      _submit(frame);

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() =>
      _submit(DeviceSignalFrame(levels: const {}));

  Future<DeviceOutputSubmissionResult> _submit(DeviceSignalFrame frame) async {
    final output = _grant?.output;
    if (output == null) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    return output.submit(frame);
  }
}
