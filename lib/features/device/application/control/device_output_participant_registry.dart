import 'device_signal_control_registry.dart';
import 'device_feature_signal_output.dart';
import 'device_session_signal_output_port.dart';
import 'device_signal_output_port.dart';

/// A Feature-owned producer category that may participate in a Device output
/// hand-off. The category is deliberately a Device contract: it identifies
/// arbitration ownership without importing any Feature model.
enum DeviceOutputParticipantSource { preset, resonance, story }

/// Feature-owned behavior attached to one exact Device connection session.
///
/// A participant never receives a BLE arbitrator or lease. Device retains
/// that authority and informs the participant only about business lifecycle
/// transitions. A Feature sends through a Device-owned typed output contract.
abstract interface class DeviceOutputParticipant {
  void onOutputGranted();

  void onOutputRevoked();

  void stop();

  void clearIntent();

  void dispose();
}

/// Immutable Device-owned context for one Feature producer instance.
///
/// The context is created only after Device has confirmed the exact target
/// session and installed its output port. A Feature receives only [output],
/// never a port, handle, lease, or BLE object.
class DeviceOutputParticipantContext {
  const DeviceOutputParticipantContext({
    required this.target,
    required this.output,
  });

  final DeviceSignalControlTarget target;
  final DeviceFeatureSignalOutput output;
}

typedef DeviceOutputParticipantFactory =
    DeviceOutputParticipant Function(DeviceOutputParticipantContext context);

/// Registry for Feature producer factories and target-scoped participants.
///
/// Device lifecycle code attaches and detaches exact targets. Features may
/// register once from their own application composition and never need to
/// derive a target from UI selection or inspect a BLE connection.
class DeviceOutputParticipantRegistry {
  final Map<DeviceOutputParticipantSource, DeviceOutputParticipantFactory>
  _factories = {};
  final Map<String, Map<DeviceOutputParticipantSource, DeviceOutputParticipant>>
  _participantsByTarget = {};
  final Map<String, DeviceSignalControlTarget> _attachedTargets = {};
  final Map<String, DeviceSignalOutputPort> _outputPortsByTarget = {};
  final Map<String, DeviceOutputParticipantSource> _grantedSourceByTarget = {};

  void registerFactory({
    required DeviceOutputParticipantSource source,
    required DeviceOutputParticipantFactory factory,
  }) {
    if (_factories.containsKey(source)) {
      throw StateError(
        'A $source Device output participant is already registered.',
      );
    }
    _factories[source] = factory;
    for (final target in _attachedTargets.values) {
      _attachParticipant(target, source, factory);
    }
  }

  void unregisterFactory(DeviceOutputParticipantSource source) {
    _factories.remove(source);
    for (final participants in _participantsByTarget.values) {
      participants.remove(source)?.dispose();
    }
  }

  void attachTarget(
    DeviceSignalControlTarget target, {
    required DeviceSignalOutputPort outputPort,
  }) {
    if (!target.isValid) {
      throw ArgumentError.value(target, 'target', 'Target must be valid.');
    }
    if (_attachedTargets.containsKey(target.key)) return;
    _attachedTargets[target.key] = target;
    _outputPortsByTarget[target.key] = outputPort;
    for (final entry in _factories.entries) {
      _attachParticipant(target, entry.key, entry.value);
    }
  }

  void revokeTarget(DeviceSignalControlTarget target) {
    _grantedSourceByTarget.remove(target.key);
    for (final participant
        in _participantsByTarget[target.key]?.values ??
            const <DeviceOutputParticipant>[]) {
      participant.onOutputRevoked();
      participant.stop();
      participant.clearIntent();
    }
  }

  /// Publishes an already-arbitrated output grant to only the owning Feature
  /// producer for this exact target/session.
  void grantTarget(
    DeviceSignalControlTarget target,
    DeviceOutputParticipantSource source,
  ) {
    _grantedSourceByTarget[target.key] = source;
    _participantsByTarget[target.key]?[source]?.onOutputGranted();
  }

  void detachTarget(DeviceSignalControlTarget target) {
    revokeTarget(target);
    final participants = _participantsByTarget.remove(target.key);
    if (participants != null) {
      for (final participant in participants.values) {
        participant.dispose();
      }
    }
    _attachedTargets.remove(target.key);
    _outputPortsByTarget.remove(target.key);
    _grantedSourceByTarget.remove(target.key);
  }

  /// Resolves the opaque output port only for Device composition.
  /// Feature factories receive [DeviceFeatureSignalOutput] instead.
  DeviceSignalOutputPort? outputPortOf(DeviceSignalControlTarget target) =>
      _outputPortsByTarget[target.key];

  DeviceOutputParticipant? participantOf(
    DeviceSignalControlTarget target,
    DeviceOutputParticipantSource source,
  ) => _participantsByTarget[target.key]?[source];

  void dispose() {
    for (final target in _attachedTargets.values.toList(growable: false)) {
      detachTarget(target);
    }
    _factories.clear();
  }

  void _attachParticipant(
    DeviceSignalControlTarget target,
    DeviceOutputParticipantSource source,
    DeviceOutputParticipantFactory factory,
  ) {
    final participants = _participantsByTarget.putIfAbsent(
      target.key,
      () => {},
    );
    if (participants.containsKey(source)) return;
    final outputPort = _outputPortsByTarget[target.key];
    if (outputPort == null) {
      throw StateError('No Device output port is attached for ${target.key}.');
    }
    final participant = factory(
      DeviceOutputParticipantContext(
        target: target,
        output: DeviceSessionFeatureSignalOutput(
          target: target,
          port: outputPort,
          producer: _producerFor(source),
        ),
      ),
    );
    participants[source] = participant;
    // A Feature may be composed after Device has already granted the current
    // source (for example after navigation restores a control surface). Its
    // new exact-session participant must receive that existing grant; it must
    // never infer permission from target selection itself.
    if (_grantedSourceByTarget[target.key] == source) {
      participant.onOutputGranted();
    }
  }

  DeviceOutputProducerId _producerFor(DeviceOutputParticipantSource source) =>
      switch (source) {
        DeviceOutputParticipantSource.preset =>
          DeviceSessionSignalOutputPort.presetProducer,
        DeviceOutputParticipantSource.resonance =>
          DeviceSessionSignalOutputPort.resonanceProducer,
        DeviceOutputParticipantSource.story =>
          DeviceSessionSignalOutputPort.storyProducer,
      };
}
