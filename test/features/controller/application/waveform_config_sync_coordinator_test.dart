import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/api_endpoints.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_editing_session.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_sync_coordinator.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late TestResources resources;
  late TestDatabase database;
  late ControllerRepositoryImpl repository;
  late SessionLifecycle lifecycle;
  late WaveformConfigEditingSession editingSession;
  late WaveformConfigSyncCoordinator Function(ApiClient api) coordinatorFor;

  setUp(() async {
    resources = TestResources();
    database = resources.own(TestDatabase(), (value) => value.close());
    repository = ControllerRepositoryImpl(
      database.db.controllerDao,
      database.db.userDao,
    );
    lifecycle = resources.own(SessionLifecycle(), (value) => value.dispose());
    editingSession = resources.own(
      WaveformConfigEditingSession(),
      (value) => value.dispose(),
    );
    await repository.initializeOfficialCatalog();
    lifecycle.beginSession('user-1');
    coordinatorFor =
        (api) => WaveformConfigSyncCoordinator(
          repository: repository,
          apiClient: api,
          lifecycle: lifecycle,
          editingSession: editingSession,
        );
  });

  tearDown(() => resources.dispose());

  test('controller.config.startup.fetches-channels-before-comparing', () async {
    final api = _RecordingConfigApiClient(delayedGets: true);
    final coordinator = coordinatorFor(api);

    final started = coordinator.startForActiveSession();
    await Future<void>.delayed(Duration.zero);
    expect(
      api.getPaths,
      containsAll([ApiEndpoints.querySwing, ApiEndpoints.queryVibration]),
    );
    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
      isNull,
    );

    api.completeGet(ApiEndpoints.querySwing, _response('cloud swing'));
    api.completeGet(ApiEndpoints.queryVibration, _response('cloud vibration'));
    await started;

    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
      isNotNull,
    );
    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.vibration),
      isNotNull,
    );
  });

  test('controller.config.startup.deduplicates-current-session', () async {
    final api = _RecordingConfigApiClient();
    final coordinator = coordinatorFor(api);

    await Future.wait([
      coordinator.startForActiveSession(),
      coordinator.startForActiveSession(),
    ]);

    expect(
      api.getPaths.where((path) => path == ApiEndpoints.querySwing),
      hasLength(1),
    );
    expect(
      api.getPaths.where((path) => path == ApiEndpoints.queryVibration),
      hasLength(1),
    );
  });

  test(
    'controller.config.pending.local-catch-up-clears-stale-snapshot',
    () async {
      final swingPayload = await repository.buildLocalChannelConfigSavePayload(
        WaveformChannel.swing,
      );
      final vibrationPayload = await repository
          .buildLocalChannelConfigSavePayload(WaveformChannel.vibration);
      final coordinator = coordinatorFor(
        _RecordingConfigApiClient(
          getResponses: {
            ApiEndpoints.querySwing: {'code': 200, 'data': swingPayload},
            ApiEndpoints.queryVibration: {
              'code': 200,
              'data': vibrationPayload,
            },
          },
        ),
      );
      await coordinator.startForActiveSession();
      final local = await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.swing,
      );
      await repository.recordRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: local,
        localHash: 'old-local-hash',
      );
      expect(
        (await repository.getPendingRemoteChannelConfig(
          WaveformChannel.swing,
        ))?.hash,
        (await repository.getLocalChannelConfigSnapshot(
          WaveformChannel.swing,
        )).hash,
      );

      expect(await coordinator.pendingForController(), isEmpty);
      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNull,
      );
    },
  );

  test('controller.config.startup.discards-stale-session-result', () async {
    final delayedApi = _RecordingConfigApiClient(delayedGets: true);
    final coordinator = coordinatorFor(delayedApi);
    final firstSession = coordinator.startForActiveSession();
    await Future<void>.delayed(Duration.zero);

    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    lifecycle.completeTermination(termination);
    lifecycle.beginSession('user-2');
    final secondSession = coordinator.startForActiveSession();
    delayedApi.completeGet(ApiEndpoints.querySwing, _response('late A swing'));
    delayedApi.completeGet(
      ApiEndpoints.queryVibration,
      _response('late A vibration'),
    );
    await firstSession;
    await secondSession;
    expect(
      delayedApi.getPaths.where((path) => path == ApiEndpoints.querySwing),
      hasLength(2),
    );
    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
      isNotNull,
    );
  });

  test('controller.config.keep-local.uploads-latest-slot-snapshot', () async {
    final waveformId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'latest local waveform',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: waveformId,
      ),
    );
    final api = _RecordingConfigApiClient();

    final result = await coordinatorFor(
      api,
    ).keepLatestLocal([WaveformChannel.swing]);

    expect(result.failed, isEmpty);
    expect(api.postPaths, [ApiEndpoints.saveSwing]);
    expect(api.postBodies.single.toString(), contains('latest local waveform'));
    expect(
      await repository.getPendingLocalUpload(WaveformChannel.swing),
      isNull,
    );
  });

  test(
    'controller.config.keep-local.retains-pending-after-upload-failure',
    () async {
      final api = _RecordingConfigApiClient(failPosts: true);
      final result = await coordinatorFor(
        api,
      ).keepLatestLocal([WaveformChannel.vibration]);

      expect(result.succeeded, isEmpty);
      expect(result.failed.keys, [WaveformChannel.vibration]);
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.vibration),
        isNotNull,
      );
    },
  );
}

Map<String, dynamic> _response(String name) => {
  'code': 200,
  'data': {
    'optionalWaveformsData': [
      {'waveformName': name, 'sliderValue': []},
    ],
  },
};

class _RecordingConfigApiClient extends ApiClient {
  _RecordingConfigApiClient({
    this.delayedGets = false,
    this.failPosts = false,
    this.emptyGets = false,
    this.getResponses = const {},
  }) : super(Dio());

  final bool delayedGets;
  final bool failPosts;
  final bool emptyGets;
  final Map<String, Map<String, dynamic>> getResponses;
  final getPaths = <String>[];
  final postPaths = <String>[];
  final postBodies = <Object?>[];
  final _getCompleters = <String, Completer<Map<String, dynamic>>>{};

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    getPaths.add(path);
    if (!delayedGets) {
      final configured = getResponses[path];
      if (configured != null) return Future.value(configured);
      if (emptyGets) {
        return Future.value(const {
          'code': 200,
          'data': {'optionalWaveformsData': []},
        });
      }
      return Future.value(
        _response(path == ApiEndpoints.querySwing ? 'swing' : 'vibration'),
      );
    }
    return (_getCompleters[path] ??= Completer<Map<String, dynamic>>()).future;
  }

  void completeGet(String path, Map<String, dynamic> response) =>
      _getCompleters[path]!.complete(response);

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    postPaths.add(path);
    postBodies.add(data);
    if (failPosts) return Future.error(StateError('network unavailable'));
    return Future.value(const {'code': 200});
  }
}
