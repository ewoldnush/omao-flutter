import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/api_endpoints.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('controller.config.remote-failure-falls-back-to-local-config', () async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    addTearDown(resources.dispose);
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    await repository.initializeOfficialCatalog();
    for (final channel in WaveformChannel.values) {
      await repository.replaceFavoriteSlotsForChannel(channel, const []);
    }

    final container = resources.providerContainer(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        apiClientProvider.overrideWithValue(_FailingConfigApiClient()),
      ],
    );
    final synced = await container.read(_syncWaveformsProvider);

    expect(synced, isFalse);
    for (final channel in WaveformChannel.values) {
      expect(
        await repository.getFavoriteSlotsByChannel(channel),
        isNotEmpty,
        reason: '${channel.name} should use its local fallback configuration',
      );
    }
  });

  test(
    'controller.config.remote-partial-failure-falls-back-per-channel',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      await repository.initializeOfficialCatalog();
      for (final channel in WaveformChannel.values) {
        await repository.replaceFavoriteSlotsForChannel(channel, const []);
      }
      final api = _PartialFailureConfigApiClient();

      final container = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          apiClientProvider.overrideWithValue(api),
        ],
      );
      final synced = await container.read(_syncWaveformsProvider);

      expect(synced, isTrue);
      final swingSlots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      expect(swingSlots, hasLength(1));
      final swingWaveform = await repository.getWaveformById(
        swingSlots.single.waveformId,
      );
      expect(swingWaveform!.name, '远端摇摆配置');
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        isNotEmpty,
        reason: '震动频道远端失败时仍必须独立回填本地配置',
      );
      expect(api.queryParametersByPath[ApiEndpoints.querySwing], {
        'scope': ConfigurationScope.omaoOne.storageCode,
      });
    },
  );
}

final _syncWaveformsProvider = Provider<Future<bool>>(
  (ref) => syncWaveformsFromRemote(ref),
);

class _FailingConfigApiClient extends ApiClient {
  _FailingConfigApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) => Future<Map<String, dynamic>>.error(StateError('network unavailable'));
}

class _PartialFailureConfigApiClient extends ApiClient {
  _PartialFailureConfigApiClient() : super(Dio());

  final queryParametersByPath = <String, Map<String, dynamic>?>{};

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    queryParametersByPath[path] = queryParameters;
    if (path == ApiEndpoints.querySwing) {
      return const {
        'code': 200,
        'data': {
          'optionalWaveformsData': [
            {'waveformName': '远端摇摆配置', 'sliderValue': []},
          ],
        },
      };
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    throw StateError('vibration network unavailable');
  }
}
