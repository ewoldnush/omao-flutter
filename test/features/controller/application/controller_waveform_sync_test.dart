import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../support/test_database.dart';

void main() {
  test('controller.config.remote-failure-falls-back-to-local-config', () async {
    final database = TestDatabase();
    addTearDown(database.close);
    final repository = ControllerRepositoryImpl(
      database.db.controllerDao,
      database.db.userDao,
    );
    await repository.initializeOfficialCatalog();
    for (final channel in WaveformChannel.values) {
      await repository.replaceFavoriteSlotsForChannel(channel, const []);
    }

    final container = ProviderContainer(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        apiClientProvider.overrideWithValue(_FailingConfigApiClient()),
      ],
    );
    addTearDown(container.dispose);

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
  }) => Future<Map<String, dynamic>>.error(StateError('network unavailable'));
}
