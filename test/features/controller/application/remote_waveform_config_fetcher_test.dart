import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/api_endpoints.dart';
import 'package:omao_app/features/controller/application/services/remote_waveform_config_fetcher.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

void main() {
  RemoteWaveformConfigFetcher fetcherFor(_ConfigApiClient client) =>
      RemoteWaveformConfigFetcher(apiClient: client);

  test(
    'controller.remote-config-fetcher.fetches-scoped-channels-and-accepts-legacy-one-response',
    () async {
      final client = _ConfigApiClient(
        responses: {
          ApiEndpoints.querySwing: _response('remote swing'),
          ApiEndpoints.queryVibration: _response('remote vibration'),
        },
      );

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(
          channels: [WaveformChannel.swing, WaveformChannel.vibration],
          configurationScope: ConfigurationScope.omaoOne,
        ),
      );

      expect(client.paths, [
        ApiEndpoints.querySwing,
        ApiEndpoints.queryVibration,
      ]);
      expect(client.queryParameters, [
        {'scope': ConfigurationScope.omaoOne.storageCode},
        {'scope': ConfigurationScope.omaoOne.storageCode},
      ]);
      final swing = batch[WaveformChannel.swing];
      final vibration = batch[WaveformChannel.vibration];
      expect(swing, isA<RemoteWaveformConfigFetchSuccess>());
      expect(vibration, isA<RemoteWaveformConfigFetchSuccess>());
      expect(
        (swing as RemoteWaveformConfigFetchSuccess)
            .payload
            .slots
            .first
            .waveform
            .name,
        'remote swing',
      );
      expect(
        (vibration as RemoteWaveformConfigFetchSuccess)
            .payload
            .slots
            .first
            .waveform
            .name,
        'remote vibration',
      );
    },
  );

  test(
    'controller.remote-config-fetcher.rejects-cross-scope-response',
    () async {
      final client = _ConfigApiClient(
        responses: {
          ApiEndpoints.queryVibration: _response(
            'one vibration',
            scope: ConfigurationScope.omaoOne,
          ),
        },
      );

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(
          channels: [WaveformChannel.vibration],
          configurationScope: ConfigurationScope.omaoMio,
        ),
      );

      expect(client.queryParameters.single, {
        'scope': ConfigurationScope.omaoMio.storageCode,
      });
      expect(
        batch[WaveformChannel.vibration],
        isA<RemoteWaveformConfigFetchFailure>().having(
          (failure) => failure.kind,
          'kind',
          RemoteWaveformConfigFetchFailureKind.invalidPayload,
        ),
      );
    },
  );

  test(
    'controller.remote-config-fetcher.starts-requested-channels-in-parallel',
    () async {
      final client = _ConfigApiClient(deferred: true);
      final future = fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(
          channels: [WaveformChannel.swing, WaveformChannel.vibration],
        ),
      );

      await Future<void>.delayed(Duration.zero);
      expect(
        client.paths,
        containsAll([ApiEndpoints.querySwing, ApiEndpoints.queryVibration]),
      );

      client.complete(ApiEndpoints.querySwing, _response('remote swing'));
      client.complete(
        ApiEndpoints.queryVibration,
        _response('remote vibration'),
      );
      final batch = await future;
      expect(batch.outcomesByChannel, hasLength(2));
    },
  );

  test(
    'controller.remote-config-fetcher.deduplicates-requested-channels',
    () async {
      final client = _ConfigApiClient();

      await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(
          channels: [
            WaveformChannel.swing,
            WaveformChannel.swing,
            WaveformChannel.vibration,
          ],
        ),
      );

      expect(client.paths, [
        ApiEndpoints.querySwing,
        ApiEndpoints.queryVibration,
      ]);
    },
  );

  test(
    'controller.remote-config-fetcher.requests-only-the-selected-channel',
    () async {
      final client = _ConfigApiClient();

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.vibration]),
      );

      expect(client.paths, [ApiEndpoints.queryVibration]);
      expect(batch.outcomesByChannel.keys, [WaveformChannel.vibration]);
    },
  );

  test(
    'controller.remote-config-fetcher.decodes-fixed-slot-positions-without-semantic-normalization',
    () async {
      final client = _ConfigApiClient(
        responses: {
          ApiEndpoints.querySwing: {
            'code': 200,
            'data': {
              'optionalWaveformsData': [
                {
                  'waveformName': '  remote custom  ',
                  'kind': 'custom',
                  'waveformKey': 'custom:remote-1',
                  'createdAt': '2025-01-02T03:04:05.000Z',
                  'updatedAt': '2025-01-03T03:04:05.000Z',
                  'sliderValue': [
                    {'value1': 7, 'value2': 8},
                  ],
                },
                {
                  'waveformName': 'official payload name',
                  'kind': 'official',
                  'officialKey': 'swing:official-1',
                  'waveformKey': 'official:swing:official-1',
                  'sliderValue': [],
                },
              ],
            },
          },
        },
      );

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.swing]),
      );
      final payload =
          (batch[WaveformChannel.swing] as RemoteWaveformConfigFetchSuccess)
              .payload;

      expect(payload.channel, WaveformChannel.swing);
      expect(payload.slots, hasLength(12));
      expect(payload.slots[0].page, 0);
      expect(payload.slots[0].index, 0);
      expect(payload.slots[0].waveform.name, 'remote custom');
      expect(payload.slots[0].waveform.waveformKey, 'custom:remote-1');
      expect(payload.slots[0].waveform.keyframes, hasLength(8));
      expect(payload.slots[1].kind, WaveformKind.official);
      expect(payload.slots[1].officialKey, 'swing:official-1');
      expect(payload.slots[2].isEmpty, isTrue);
    },
  );

  test(
    'controller.remote-config-fetcher.keeps-success-when-other-channel-fails',
    () async {
      final client = _ConfigApiClient(
        responses: {ApiEndpoints.querySwing: _response('remote swing')},
        errors: {ApiEndpoints.queryVibration: StateError('offline')},
      );

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(
          channels: [WaveformChannel.swing, WaveformChannel.vibration],
        ),
      );

      expect(
        batch[WaveformChannel.swing],
        isA<RemoteWaveformConfigFetchSuccess>(),
      );
      final failure =
          batch[WaveformChannel.vibration] as RemoteWaveformConfigFetchFailure;
      expect(failure.kind, RemoteWaveformConfigFetchFailureKind.unexpected);
      expect(failure.diagnostics, isNotEmpty);
    },
  );

  test(
    'controller.remote-config-fetcher.reports-invalid-payload-per-channel',
    () async {
      final client = _ConfigApiClient(
        responses: {
          ApiEndpoints.querySwing: {
            'code': 200,
            'data': {'optionalWaveformsData': const []},
          },
        },
      );

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.swing]),
      );

      final failure =
          batch[WaveformChannel.swing] as RemoteWaveformConfigFetchFailure;
      expect(failure.kind, RemoteWaveformConfigFetchFailureKind.invalidPayload);
    },
  );

  test(
    'controller.remote-config-fetcher.rejects-each-invalid-transport-payload-shape',
    () async {
      final invalidResponses = <Map<String, dynamic>>[
        {
          'code': 500,
          'data': {'optionalWaveformsData': []},
        },
        {'code': 200},
        {'code': 200, 'data': <String, dynamic>{}},
        {
          'code': 200,
          'data': {
            'optionalWaveformsData': List.generate(
              13,
              (_) => {'waveformName': 'too many'},
            ),
          },
        },
        {
          'code': 200,
          'data': {
            'optionalWaveformsData': [42],
          },
        },
        {
          'code': 200,
          'data': {
            'optionalWaveformsData': [
              {'waveformName': 'bad kind', 'kind': 'unknown'},
            ],
          },
        },
        {
          'code': 200,
          'data': {
            'optionalWaveformsData': [
              {'waveformName': 'missing official identity', 'kind': 'official'},
            ],
          },
        },
        {
          'code': 200,
          'data': {
            'optionalWaveformsData': [
              {'kind': 'custom'},
            ],
          },
        },
        {
          'code': 200,
          'data': {
            'optionalWaveformsData': [
              {'waveformName': 'bad timestamp', 'createdAt': 'not-a-date'},
            ],
          },
        },
        {
          'code': 200,
          'data': {
            'optionalWaveformsData': [
              {'waveformName': 'keyed', 'waveformKey': 'custom:keyed'},
              {'waveformName': 'keyless'},
            ],
          },
        },
      ];

      for (final response in invalidResponses) {
        final batch = await fetcherFor(
          _ConfigApiClient(responses: {ApiEndpoints.querySwing: response}),
        ).fetch(
          RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.swing]),
        );
        final failure =
            batch[WaveformChannel.swing] as RemoteWaveformConfigFetchFailure;
        expect(
          failure.kind,
          RemoteWaveformConfigFetchFailureKind.invalidPayload,
        );
      }
    },
  );

  test(
    'controller.remote-config-fetcher.classifies-bad-http-response-as-malformed',
    () async {
      final client = _ConfigApiClient(
        errors: {
          ApiEndpoints.querySwing: DioException(
            requestOptions: RequestOptions(path: ApiEndpoints.querySwing),
            type: DioExceptionType.badResponse,
          ),
        },
      );

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.swing]),
      );

      final failure =
          batch[WaveformChannel.swing] as RemoteWaveformConfigFetchFailure;
      expect(
        failure.kind,
        RemoteWaveformConfigFetchFailureKind.malformedResponse,
      );
    },
  );

  test(
    'controller.remote-config-fetcher.classifies-network-error-as-transport',
    () async {
      final client = _ConfigApiClient(
        errors: {
          ApiEndpoints.querySwing: DioException(
            requestOptions: RequestOptions(path: ApiEndpoints.querySwing),
            type: DioExceptionType.connectionError,
          ),
        },
      );

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.swing]),
      );

      final failure =
          batch[WaveformChannel.swing] as RemoteWaveformConfigFetchFailure;
      expect(failure.kind, RemoteWaveformConfigFetchFailureKind.transport);
    },
  );

  test(
    'controller.remote-config-fetcher.classifies-format-error-as-malformed',
    () async {
      final client = _ConfigApiClient(
        errors: {ApiEndpoints.querySwing: const FormatException('bad json')},
      );

      final batch = await fetcherFor(client).fetch(
        RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.swing]),
      );

      final failure =
          batch[WaveformChannel.swing] as RemoteWaveformConfigFetchFailure;
      expect(
        failure.kind,
        RemoteWaveformConfigFetchFailureKind.malformedResponse,
      );
    },
  );

  test('controller.remote-config-fetcher.exposes-immutable-results', () async {
    final successClient = _ConfigApiClient();
    final success = await fetcherFor(successClient).fetch(
      RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.swing]),
    );
    final payload =
        (success[WaveformChannel.swing] as RemoteWaveformConfigFetchSuccess)
            .payload;
    expect(() => success.outcomesByChannel.clear(), throwsUnsupportedError);
    expect(() => payload.slots.clear(), throwsUnsupportedError);

    final failureClient = _ConfigApiClient(
      errors: {ApiEndpoints.querySwing: StateError('unexpected')},
    );
    final failureBatch = await fetcherFor(failureClient).fetch(
      RemoteWaveformConfigFetchRequest(channels: [WaveformChannel.swing]),
    );
    final failure =
        failureBatch[WaveformChannel.swing] as RemoteWaveformConfigFetchFailure;
    expect(() => failure.diagnostics.clear(), throwsUnsupportedError);
  });

  test('controller.remote-config-fetcher.rejects-empty-request', () {
    expect(
      () => RemoteWaveformConfigFetchRequest(channels: const []),
      throwsArgumentError,
    );
  });
}

Map<String, dynamic> _response(String name, {ConfigurationScope? scope}) => {
  'code': 200,
  'data': {
    if (scope != null) 'scope': scope.storageCode,
    'optionalWaveformsData': [
      {'waveformName': name, 'sliderValue': []},
    ],
  },
};

class _ConfigApiClient extends ApiClient {
  _ConfigApiClient({
    this.deferred = false,
    this.responses = const {},
    this.errors = const {},
  }) : super(Dio());

  final bool deferred;
  final Map<String, Map<String, dynamic>> responses;
  final Map<String, Object> errors;
  final paths = <String>[];
  final queryParameters = <Map<String, dynamic>?>[];
  final _completers = <String, Completer<Map<String, dynamic>>>{};

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    paths.add(path);
    this.queryParameters.add(queryParameters);
    final error = errors[path];
    if (error != null) return Future.error(error);
    if (deferred) {
      return (_completers[path] ??= Completer<Map<String, dynamic>>()).future;
    }
    return Future.value(
      responses[path] ??
          _response(path == ApiEndpoints.querySwing ? 'swing' : 'vibration'),
    );
  }

  void complete(String path, Map<String, dynamic> response) =>
      _completers[path]!.complete(response);
}
