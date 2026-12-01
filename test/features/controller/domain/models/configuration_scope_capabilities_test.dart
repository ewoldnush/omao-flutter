import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/features/controller/domain/models/configuration_scope_capabilities.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

void main() {
  test('controller.configuration-scope.channels.matches-product-contract', () {
    expect(ConfigurationScope.omaoOne.supportedWaveformChannels, {
      WaveformChannel.swing,
      WaveformChannel.vibration,
    });
    expect(ConfigurationScope.omaoMio.supportedWaveformChannels, {
      WaveformChannel.vibration,
    });
  });
}
