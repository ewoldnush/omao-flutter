import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/controller_waveform_config_codec.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

void main() {
  test(
    'controller.config.save-payload-includes-official-key-only-for-official',
    () {
      final payload = ControllerWaveformConfigCodec.buildSavePayload([
        const [
          Waveform(
            id: 1,
            waveformKey: 'official.swing.remote-reference',
            name: '官方引用',
            channel: WaveformChannel.swing,
            kind: WaveformKind.official,
            officialKey: 'official.swing.remote-reference',
            isBuiltIn: true,
          ),
          Waveform(
            id: 2,
            waveformKey: 'custom:my-waveform',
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
      expect(official['kind'], 'official');
      expect(official['waveformKey'], 'official.swing.remote-reference');
      expect(custom.containsKey('officialKey'), isFalse);
      expect(custom['kind'], 'custom');
      expect(custom['waveformKey'], 'custom:my-waveform');
    },
  );

  test('controller.config.remote-codec-rejects-mixed-waveform-keys', () {
    expect(
      ControllerWaveformConfigCodec.decodeRemoteSlots(
        channel: WaveformChannel.swing,
        response: {
          'code': 200,
          'data': {
            'optionalWaveformsData': [
              {
                'waveformName': '有 key',
                'kind': 'custom',
                'waveformKey': 'custom:one',
              },
              {'waveformName': '无 key', 'kind': 'custom'},
            ],
          },
        },
      ),
      isNull,
    );
  });

  test('controller.config.remote-codec-rejects-invalid-timestamp', () {
    expect(
      ControllerWaveformConfigCodec.decodeRemoteSlots(
        channel: WaveformChannel.swing,
        response: {
          'code': 200,
          'data': {
            'optionalWaveformsData': [
              {
                'waveformName': '时间非法',
                'kind': 'custom',
                'createdAt': 'not-a-timestamp',
              },
            ],
          },
        },
      ),
      isNull,
    );
  });

  test('controller.config.remote-codec-rejects-invalid-kind', () {
    expect(
      ControllerWaveformConfigCodec.decodeRemoteSlots(
        channel: WaveformChannel.swing,
        response: {
          'code': 200,
          'data': {
            'optionalWaveformsData': [
              {'waveformName': '类型非法', 'kind': 'remote-custom'},
            ],
          },
        },
      ),
      isNull,
    );
  });

  test('controller.config.remote-codec-rejects-empty-channel-response', () {
    expect(
      ControllerWaveformConfigCodec.decodeRemoteSlots(
        channel: WaveformChannel.swing,
        response: const {
          'code': 200,
          'data': {'optionalWaveformsData': []},
        },
      ),
      isNull,
    );
  });

  test('controller.config.remote-codec-rejects-overlong-channel-response', () {
    expect(
      ControllerWaveformConfigCodec.decodeRemoteSlots(
        channel: WaveformChannel.swing,
        response: {
          'code': 200,
          'data': {
            'optionalWaveformsData': List.generate(
              ControllerWaveformConfigCodec.totalSlots + 1,
              (index) =>
                  index == 0
                      ? {'waveformName': '第一个有效波形', 'kind': 'custom'}
                      : <String, dynamic>{},
            ),
          },
        },
      ),
      isNull,
    );
  });

  test(
    'controller.config.remote-codec-rejects-explicit-twelve-empty-slots',
    () {
      expect(
        ControllerWaveformConfigCodec.decodeRemoteSlots(
          channel: WaveformChannel.swing,
          response: {
            'code': 200,
            'data': {
              'optionalWaveformsData': List<Map<String, dynamic>>.generate(
                12,
                (_) => const {},
              ),
            },
          },
        ),
        isNull,
      );
    },
  );
}
