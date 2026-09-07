import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/controller_waveform_config_codec.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

void main() {
  test('controller.config.save-payload-includes-official-key-only-for-official', () {
    final payload = ControllerWaveformConfigCodec.buildSavePayload([
      const [
        Waveform(
          id: 1,
          name: '官方引用',
          channel: WaveformChannel.swing,
          kind: WaveformKind.official,
          officialKey: 'official.swing.remote-reference',
          isBuiltIn: true,
        ),
        Waveform(
          id: 2,
          name: '我的自定义',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      ],
    ]);

    final entries = payload['optionalWaveformsData']! as List<dynamic>;
    final official = entries[0] as Map<String, dynamic>;
    final custom = entries[1] as Map<String, dynamic>;
    expect(official['officialKey'], 'official.swing.remote-reference');
    expect(custom.containsKey('officialKey'), isFalse);
  });
}
