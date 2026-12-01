import '../../../../core/devices/models/configuration_scope.dart';
import 'waveform.dart';

/// Controller capabilities that are statically owned by a configuration scope.
///
/// Product identity selects a [ConfigurationScope]; downstream controller
/// components must use this contract instead of introducing product branches.
extension ControllerConfigurationScopeCapabilities on ConfigurationScope {
  Set<WaveformChannel> get supportedWaveformChannels => switch (this) {
    ConfigurationScope.omaoOne => const {
      WaveformChannel.swing,
      WaveformChannel.vibration,
    },
    ConfigurationScope.omaoMio => const {WaveformChannel.vibration},
  };
}
