import '../../../device/application/control/device_feature_signal_output.dart';
import '../../../device/application/control/device_output_participant_registry.dart';
import '../../../device/application/control/device_session_signal_output_port.dart';
import '../../../device/application/control/device_signal_control_registry.dart';
import '../../../device/application/control/device_signal_output_port.dart';

/// Story-owned adapter for one Device-granted output participant.
///
/// It never resolves UI selection or a Device domain. Only the participant
/// receiving [onOutputGranted] selects the exact target/session port.
class StoryDeviceSignalOutput implements DeviceStorySignalOutput {
  var _active = true;
  final Map<String, DeviceOutputParticipantContext> _contexts = {};
  DeviceOutputParticipantContext? _activeContext;

  @override
  DeviceOutputProducerId get producer =>
      DeviceSessionSignalOutputPort.storyProducer;

  @override
  DeviceSignalControlTarget get target =>
      _activeContext?.target ??
      (throw StateError('No Device participant has granted Story output.'));

  void attach(DeviceOutputParticipantContext context) {
    if (_active) _contexts[context.target.key] = context;
  }

  void grant(DeviceOutputParticipantContext context) {
    if (_active && _contexts[context.target.key] == context) {
      _activeContext = context;
    }
  }

  bool isActiveFor(DeviceSignalControlTarget target) =>
      _activeContext?.target.key == target.key;

  void revoke(DeviceSignalControlTarget target) {
    if (isActiveFor(target)) _activeContext = null;
  }

  void detach(DeviceSignalControlTarget target) {
    _contexts.remove(target.key);
    revoke(target);
  }

  void deactivate() {
    _active = false;
    _activeContext = null;
    _contexts.clear();
  }

  @override
  Future<void> prepare() async {}

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) =>
      _submit(frame);

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() =>
      _submit(DeviceSignalFrame(levels: const {}));

  Future<DeviceOutputSubmissionResult> _submit(DeviceSignalFrame frame) async {
    final port = _active ? _activeContext?.outputPort : null;
    final handle = port?.handleFor(producer);
    if (port == null || handle == null) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    return port.submit(handle: handle, frame: frame);
  }
}

/// Feature participant that scopes the Story bridge output to one Device
/// target/session. Device retains all lease and BLE ownership.
class StoryOutputParticipant implements DeviceOutputParticipant {
  StoryOutputParticipant({
    required StoryDeviceSignalOutput output,
    required DeviceOutputParticipantContext context,
  }) : _output = output,
       _context = context {
    _output.attach(context);
  }

  final StoryDeviceSignalOutput _output;
  final DeviceOutputParticipantContext _context;

  @override
  void onOutputGranted() => _output.grant(_context);

  @override
  void onOutputRevoked() {
    if (_output.isActiveFor(_context.target)) {
      _output.submitIdle();
    }
    _output.revoke(_context.target);
  }

  @override
  void stop() {
    if (_output.isActiveFor(_context.target)) _output.submitIdle();
  }

  @override
  void clearIntent() {
    if (_output.isActiveFor(_context.target)) _output.submitIdle();
  }

  @override
  void dispose() {
    if (_output.isActiveFor(_context.target)) _output.submitIdle();
    _output.detach(_context.target);
  }
}
