import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/controller_waveform_config_codec.dart';
import 'package:omao_app/features/controller/data/remote_waveform_config_normalizer.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

void main() {
  const normalizer = RemoteWaveformConfigNormalizer();

  RemoteWaveformConfigNormalizationResult normalize(
    Map<String, dynamic> response, {
    Map<String, String> officialKeysByWaveformKey = const {},
    Map<String, String> officialKeysByName = const {},
  }) {
    final slots =
        ControllerWaveformConfigCodec.decodeRemoteSlots(
          channel: WaveformChannel.swing,
          response: response,
        )!;
    return normalizer.normalize(
      RemoteWaveformConfigNormalizationRequest(
        channel: WaveformChannel.swing,
        slots: slots,
        officialKeysByWaveformKey: officialKeysByWaveformKey,
        officialKeysByName: officialKeysByName,
      ),
    );
  }

  test(
    'controller.remote-config-normalizer.maps-keyed-official-and-custom-slots',
    () {
      final result = normalize(
        _response([
          {
            'waveformName': 'remote official',
            'kind': 'official',
            'waveformKey': 'official:swing:one',
            'officialKey': 'swing.one',
            'sliderValue': [],
          },
          {
            'waveformName': 'remote custom',
            'kind': 'custom',
            'waveformKey': 'custom:one',
            'sliderValue': [
              {'value1': 10},
            ],
          },
        ]),
        officialKeysByWaveformKey: {'official:swing:one': 'swing.one'},
      );

      expect(result, isA<ValidRemoteWaveformConfigNormalization>());
      final snapshot =
          (result as ValidRemoteWaveformConfigNormalization).snapshot;
      expect(snapshot.slots, hasLength(12));
      expect(snapshot.slots[0].officialKey, 'swing.one');
      expect(snapshot.slots[1].name, 'remote custom');
      expect(snapshot.slots[1].waveformKey, 'custom:one');
      expect(snapshot.slots[1].sliderValues, const [
        [10, 0, 0, 0, 0, 0, 0, 0],
      ]);
    },
  );

  test(
    'controller.remote-config-normalizer.uses-name-index-only-for-keyless-legacy-payload',
    () {
      final result = normalize(
        _response([
          {'waveformName': 'legacy official', 'sliderValue': []},
          {'waveformName': 'legacy custom', 'sliderValue': []},
        ]),
        officialKeysByName: {'legacy official': 'swing.legacy'},
      );

      final snapshot =
          (result as ValidRemoteWaveformConfigNormalization).snapshot;
      expect(snapshot.slots[0].officialKey, 'swing.legacy');
      expect(snapshot.slots[1].name, 'legacy custom');
    },
  );

  test(
    'controller.remote-config-normalizer.rejects-each-local-catalog-identity-conflict',
    () {
      final requests = [
        normalize(
          _response([
            {
              'waveformName': 'unknown official',
              'kind': 'official',
              'waveformKey': 'official:unknown',
              'officialKey': 'swing.unknown',
              'sliderValue': [],
            },
          ]),
        ),
        normalize(
          _response([
            {
              'waveformName': 'pretends custom',
              'kind': 'custom',
              'waveformKey': 'official:swing:one',
              'sliderValue': [],
            },
          ]),
          officialKeysByWaveformKey: {'official:swing:one': 'swing.one'},
        ),
        normalize(
          _response([
            {
              'waveformName': 'mismatched official',
              'kind': 'official',
              'waveformKey': 'official:swing:one',
              'officialKey': 'swing.two',
              'sliderValue': [],
            },
          ]),
          officialKeysByWaveformKey: {'official:swing:one': 'swing.one'},
        ),
        normalize(
          _response([
            {
              'waveformName': '',
              'waveformKey': 'custom:unnamed',
              'sliderValue': [],
            },
          ]),
        ),
        normalize(
          _response([
            {
              'waveformName': 'keyless unknown official',
              'kind': 'official',
              'officialKey': 'swing.unknown',
              'sliderValue': [],
            },
          ]),
        ),
      ];

      for (final result in requests) {
        expect(result, isA<InvalidRemoteWaveformConfigNormalization>());
        expect(
          (result as InvalidRemoteWaveformConfigNormalization).diagnostics,
          isNotEmpty,
        );
      }
    },
  );

  test(
    'controller.remote-config-normalizer.freezes-request-inputs-and-diagnostics',
    () {
      final slots =
          ControllerWaveformConfigCodec.decodeRemoteSlots(
            channel: WaveformChannel.swing,
            response: _response([
              {'waveformName': 'legacy custom', 'sliderValue': []},
            ]),
          )!;
      final byKey = <String, String>{};
      final byName = <String, String>{};
      final request = RemoteWaveformConfigNormalizationRequest(
        channel: WaveformChannel.swing,
        slots: slots,
        officialKeysByWaveformKey: byKey,
        officialKeysByName: byName,
      );
      byKey['later'] = 'changed';
      byName['later'] = 'changed';

      expect(request.officialKeysByWaveformKey, isEmpty);
      expect(request.officialKeysByName, isEmpty);
      expect(() => request.slots.clear(), throwsUnsupportedError);
      expect(() => request.officialKeysByName.clear(), throwsUnsupportedError);
    },
  );
}

Map<String, dynamic> _response(List<Map<String, dynamic>> slots) => {
  'code': 200,
  'data': {'optionalWaveformsData': slots},
};
