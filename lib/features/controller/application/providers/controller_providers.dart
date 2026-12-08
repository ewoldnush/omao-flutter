import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/devices/models/configuration_scope.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/network_availability_service.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../../../core/database/daos/controller_dao.dart';
import '../../data/controller_repository_impl.dart' as controller_data;
import '../../data/device_official_catalog_sources.dart';
import '../../domain/models/favorite_slot.dart' as domain;
import '../../domain/models/configuration_scope_capabilities.dart';
import '../../domain/models/waveform.dart';
import '../../domain/repositories/controller_repository.dart';
import '../services/waveform_player_service.dart';
import '../services/waveform_playback_registry.dart';
import '../services/waveform_usage_log_service.dart';
import '../services/waveform_config_editing_session.dart';
import '../services/waveform_config_sync_coordinator.dart';
import '../services/waveform_mutation_coordinator.dart';
import '../services/controller_sync_presentation_gate.dart';
import '../services/controller_catalog_initialization_coordinator.dart';
import '../services/controller_configuration_reset_coordinator.dart';
import '../services/controller_configuration_repair_coordinator.dart';
import '../models/controller_catalog_initialization_result.dart';
import '../models/mio_controller_preset.dart';
import 'mio_controller_preset_providers.dart';
import '../../domain/models/controller_preset_candidates.dart';
import '../../domain/services/official_catalog_authority_resolver.dart';
import '../../domain/services/official_catalog_snapshot_validator.dart';
import '../../domain/services/favorite_slot_preset_resolver.dart';
import '../../../device/application/connection/device_usage_context.dart';
import '../../../device/application/providers/device_binding_providers.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../device/application/connection/device_context_provider.dart';
import '../../../device/domain/models/device_context.dart';
import '../../../device/domain/models/device_capability.dart';
import '../../../device/domain/models/device_connection_state.dart';
import '../../../device/application/control/device_target_provider.dart';
import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_control_target.dart';
part 'controller_providers.g.dart';

/// Replace a product source here when its independent catalog is available.
final deviceOfficialCatalogSourcesProvider =
    Provider<DeviceOfficialCatalogSources>(
      (ref) => DeviceOfficialCatalogSources(),
    );

/// Repository view for MIO's independent configuration scope. It uses the
/// same catalog/repair machinery as ONE, but all rows are isolated by scope.
final mioControllerRepositoryProvider = Provider<ControllerRepository>((ref) {
  final storage = ref.watch(userStorageNotifierProvider).requireValue;
  return controller_data.ControllerRepositoryImpl(
    storage.db.controllerDao,
    storage.db.userDao,
    writeCoordinator: storage.writeCoordinator,
    bundledCatalogSource: ref.watch(deviceOfficialCatalogSourcesProvider).mio,
    configurationScope: ConfigurationScope.omaoMio,
  );
});

@riverpod
ControllerRepository controllerRepository(Ref ref) {
  return ref.watch(
    controllerRepositoryForScopeProvider(ConfigurationScope.omaoOne),
  );
}

/// Provides a repository bound to one product configuration scope.
///
/// The returned repository is safe for Controller and device-facing callers:
/// all waveform, favorite-slot, catalog and remote-sync reads are restricted
/// to [scope]. Do not construct a repository from a raw database DAO in those
/// callers, since that bypasses the product boundary.
@riverpod
ControllerRepository controllerRepositoryForScope(
  Ref ref,
  ConfigurationScope scope,
) {
  final storage = ref.watch(userStorageNotifierProvider).requireValue;
  final db = storage.db;
  return controller_data.ControllerRepositoryImpl(
    ControllerDao.forScope(db, scope),
    db.userDao,
    writeCoordinator: storage.writeCoordinator,
    configurationScope: scope,
  );
}

final waveformUsageLogServiceProvider = Provider<WaveformUsageLogService>((
  ref,
) {
  return WaveformUsageLogService(
    repository: ref.watch(controllerRepositoryProvider),
    apiClient: ref.watch(apiClientProvider),
    deviceBindingRepository: ref.watch(deviceBindingRepositoryProvider),
    // ONE usage attribution follows its page's exact Device target. It never
    // falls back to whichever device another feature last interacted with.
    deviceUsageContext:
        () => DeviceUsageContext.fromSelectedDevice(
          ref
              .read(
                controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
              )
              .runtime,
        ),
    sessionLifecycle: ref.watch(sessionLifecycleProvider),
  );
});

final waveformConfigSyncCoordinatorProvider =
    Provider<WaveformConfigSyncCoordinator>((ref) {
      // Keep the default ONE coordinator bound to the public repository
      // provider. Besides preserving the normal scope-bound wiring, this
      // allows callers/tests that explicitly override the repository to get a
      // coordinator over the same repository rather than accidentally opening
      // user storage through the family provider.
      return WaveformConfigSyncCoordinator(
        repository: ref.watch(controllerRepositoryProvider),
        apiClient: ref.watch(apiClientProvider),
        lifecycle: ref.watch(sessionLifecycleProvider),
        editingSession: ref.watch(waveformConfigEditingSessionProvider),
        configurationScope: ConfigurationScope.omaoOne,
        onStateChanged: () {
          ref.read(waveformConfigSyncVersionProvider.notifier).state++;
        },
        onConfigDataChanged: () {
          ref
              .read(controllerConfigurationReadRefreshProvider.notifier)
              .publishCommittedChange();
        },
      );
    });

@riverpod
WaveformConfigSyncCoordinator waveformConfigSyncCoordinatorForScope(
  Ref ref,
  ConfigurationScope scope,
) {
  return WaveformConfigSyncCoordinator(
    repository: ref.watch(controllerRepositoryForScopeProvider(scope)),
    apiClient: ref.watch(apiClientProvider),
    lifecycle: ref.watch(sessionLifecycleProvider),
    editingSession: ref.watch(waveformConfigEditingSessionProvider),
    configurationScope: scope,
    onStateChanged: () {
      ref.read(waveformConfigSyncVersionProvider.notifier).state++;
    },
    onConfigDataChanged: () {
      ref
          .read(controllerConfigurationReadRefreshProvider.notifier)
          .publishCommittedChange();
    },
  );
}

final networkAvailabilityServiceProvider = Provider<NetworkAvailabilityService>(
  (ref) => ConnectivityNetworkAvailabilityService(),
);

/// Monotonically changes after remote configuration state is persisted.
/// ControllerProductPage uses it to consume a background result that arrives after
/// the screen has already been displayed.
final waveformConfigSyncVersionProvider = StateProvider<int>((ref) => 0);

/// Broadcasts a committed controller-configuration change to local read
/// providers. This is deliberately only an in-memory invalidation revision:
/// it is neither a database version nor a remote synchronization revision.
///
/// Call [publishCommittedChange] only after the database transaction has
/// returned successfully. Transaction rollback, validation rejection and
/// in-memory draft changes must not publish a new revision.
class ControllerConfigurationReadRefresh extends Notifier<int> {
  @override
  int build() => 0;

  int publishCommittedChange() => state = state + 1;
}

final controllerConfigurationReadRefreshProvider =
    NotifierProvider<ControllerConfigurationReadRefresh, int>(
      ControllerConfigurationReadRefresh.new,
    );

/// Process-wide playback facts used by mutation coordinators to protect active
/// waveform references. Output producers register their own source/channel
/// activity; UI widgets do not infer this state from selection state.
final waveformPlaybackRegistryProvider = Provider<WaveformPlaybackRegistry>((
  ref,
) {
  final registry = WaveformPlaybackRegistry();
  ref.onDispose(registry.dispose);
  return registry;
});

/// UI mutation boundary for controller configuration writes.
final waveformMutationCoordinatorProvider =
    Provider<WaveformMutationCoordinator>((ref) {
      return WaveformMutationCoordinator(
        repository: ref.watch(controllerRepositoryProvider),
        playbackRegistry: ref.watch(waveformPlaybackRegistryProvider),
        publishReadRefresh: () {
          return ref
              .read(controllerConfigurationReadRefreshProvider.notifier)
              .publishCommittedChange();
        },
      );
    });

/// Scope-bound mutation entry point for product-specific editor routes.
///
/// The legacy provider above remains the ONE default. New product surfaces
/// must use this family so their local writes cannot accidentally use ONE's
/// repository merely because the UI model is shared.
final waveformMutationCoordinatorForScopeProvider = Provider.autoDispose
    .family<WaveformMutationCoordinator, ConfigurationScope>(
      (ref, scope) => WaveformMutationCoordinator(
        repository: ref.watch(controllerRepositoryForScopeProvider(scope)),
        playbackRegistry: ref.watch(waveformPlaybackRegistryProvider),
        publishReadRefresh:
            () =>
                ref
                    .read(controllerConfigurationReadRefreshProvider.notifier)
                    .publishCommittedChange(),
      ),
    );

/// Limits retry noise for deterministic historical-data conflicts while still
/// allowing a repaired database to be retried after its storage epoch changes.
class ControllerCatalogRetryGate {
  ControllerCatalogRetryGate({
    DateTime Function()? now,
    this.retryDelay = const Duration(seconds: 30),
  }) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Duration retryDelay;
  int? _failedStorageEpoch;
  String? _errorFingerprint;
  DateTime? _failedAt;

  bool shouldRetry(int storageEpoch) {
    if (_failedStorageEpoch != storageEpoch || _failedAt == null) return true;
    return _now().difference(_failedAt!) >= retryDelay;
  }

  void recordFailure(int storageEpoch, Object error) {
    _failedStorageEpoch = storageEpoch;
    _errorFingerprint = error.toString();
    _failedAt = _now();
  }

  void recordSuccess(int storageEpoch) {
    if (_failedStorageEpoch == storageEpoch) {
      _failedStorageEpoch = null;
      _errorFingerprint = null;
      _failedAt = null;
    }
  }

  String? get errorFingerprint => _errorFingerprint;
}

final controllerCatalogRetryGateProvider = Provider<ControllerCatalogRetryGate>(
  (ref) => ControllerCatalogRetryGate(),
);

/// Builds the catalog initializer for the currently opened user database.
/// Remote official-catalog caching has not been connected yet, so the resolver
/// deliberately falls back to the bundled snapshot without network I/O.
final controllerCatalogInitializationCoordinatorProvider =
    Provider<ControllerCatalogInitializationCoordinator>((ref) {
      final storage = ref.watch(userStorageNotifierProvider).requireValue;
      return ControllerCatalogInitializationCoordinator(
        authorityResolver: OfficialCatalogAuthorityResolver(
          cacheStore: const _NoRemoteOfficialCatalogCacheStore(),
          bundledSource: ref.read(deviceOfficialCatalogSourcesProvider).one,
          supportedCacheSchemaVersion: 1,
        ),
        snapshotValidator: const OfficialCatalogSnapshotValidator(),
        repairCoordinator: ControllerConfigurationRepairCoordinator(
          ControllerDao.forScope(storage.db, ConfigurationScope.omaoOne),
        ),
        targetChannels: ConfigurationScope.omaoOne.supportedWaveformChannels,
        publishReadRefresh: () {
          return ref
              .read(controllerConfigurationReadRefreshProvider.notifier)
              .publishCommittedChange();
        },
      );
    });

final mioControllerCatalogInitializationCoordinatorProvider =
    Provider<ControllerCatalogInitializationCoordinator>((ref) {
      final storage = ref.watch(userStorageNotifierProvider).requireValue;
      return ControllerCatalogInitializationCoordinator(
        authorityResolver: OfficialCatalogAuthorityResolver(
          cacheStore: const _NoRemoteOfficialCatalogCacheStore(),
          bundledSource: ref.read(deviceOfficialCatalogSourcesProvider).mio,
          supportedCacheSchemaVersion: 1,
        ),
        snapshotValidator: const OfficialCatalogSnapshotValidator(),
        repairCoordinator: ControllerConfigurationRepairCoordinator(
          ControllerDao.scoped(
            storage.db.controllerDao,
            ConfigurationScope.omaoMio,
          ),
        ),
        targetChannels: ConfigurationScope.omaoMio.supportedWaveformChannels,
        publishReadRefresh:
            () =>
                ref
                    .read(controllerConfigurationReadRefreshProvider.notifier)
                    .publishCommittedChange(),
      );
    });

/// Builds the explicitly-authorized reset coordinator for the currently
/// opened user database. It deliberately shares the same Authority and repair
/// dependencies as normal initialization, but callers must still provide a
/// current session lease and explicit user authorization.
final controllerConfigurationResetCoordinatorProvider =
    Provider<ControllerConfigurationResetCoordinator>((ref) {
      final storage = ref.watch(userStorageNotifierProvider).requireValue;
      return ControllerConfigurationResetCoordinator(
        authorityResolver: OfficialCatalogAuthorityResolver(
          cacheStore: const _NoRemoteOfficialCatalogCacheStore(),
          bundledSource: ref.read(deviceOfficialCatalogSourcesProvider).one,
          supportedCacheSchemaVersion: 1,
        ),
        snapshotValidator: const OfficialCatalogSnapshotValidator(),
        repairCoordinator: ControllerConfigurationRepairCoordinator(
          ControllerDao.forScope(storage.db, ConfigurationScope.omaoOne),
        ),
        targetChannels: ConfigurationScope.omaoOne.supportedWaveformChannels,
        publishReadRefresh: () {
          return ref
              .read(controllerConfigurationReadRefreshProvider.notifier)
              .publishCommittedChange();
        },
      );
    });

/// Initializes controller data for one opened user database.
///
/// [userStorageEpochProvider] is a hard dependency: a login, account switch,
/// or reopened user storage always gets a fresh attempt. Historical per-user
/// data is reconciled by the same initialization coordinator as a pristine
/// catalog. Database-schema initialization must have completed before
/// [controllerRepositoryProvider] can exist.
final controllerCatalogInitializationProvider =
    FutureProvider<ControllerCatalogInitializationResult>((ref) async {
      final storageEpoch = ref.watch(userStorageEpochProvider);
      final retryGate = ref.read(controllerCatalogRetryGateProvider);
      late final UserStorageService storage;
      try {
        // The controller page can be built while the per-user database is
        // still opening. Wait for that normal loading state rather than
        // asserting it has a value.
        storage = await _awaitUserStorage(ref);
      } catch (error, stackTrace) {
        AppLogger().error(
          '[ControllerCatalog] user storage unavailable '
          '(storageEpoch=$storageEpoch)',
          error: error,
          stackTrace: stackTrace,
        );
        return _initializationFailure(
          retryGate: retryGate,
          storageEpoch: storageEpoch,
          code:
              ControllerCatalogInitializationFailureCode.userStorageUnavailable,
          phase: ControllerCatalogInitializationPhase.awaitingUserStorage,
          diagnostics: [error],
        );
      }

      try {
        final lifecycle = ref.read(sessionLifecycleProvider);
        final outcome = await storage.writeCoordinator.run(
          'controller.catalog.initialize',
          () => ref
              .read(controllerCatalogInitializationCoordinatorProvider)
              .initialize(
                ControllerCatalogInitializationRequest(
                  lease: lifecycle.requireActiveLease(),
                  storageEpoch: storageEpoch,
                ),
              ),
        );
        return _mapControllerCatalogInitializationOutcome(
          outcome: outcome,
          retryGate: retryGate,
          storageEpoch: storageEpoch,
        );
      } catch (error, stackTrace) {
        AppLogger().error(
          '[ControllerCatalog] unexpected initialization failure '
          '(storageEpoch=$storageEpoch)',
          error: error,
          stackTrace: stackTrace,
        );
        return _initializationFailure(
          retryGate: retryGate,
          storageEpoch: storageEpoch,
          code: ControllerCatalogInitializationFailureCode.unexpected,
          phase: ControllerCatalogInitializationPhase.resolvingAuthority,
          diagnostics: [error],
        );
      }
    });

final mioControllerCatalogRetryGateProvider =
    Provider<ControllerCatalogRetryGate>((ref) => ControllerCatalogRetryGate());

/// MIO uses the same authority validation, repair and read-refresh pipeline as
/// ONE, but targets only its scoped vibration catalog rows.
final mioControllerCatalogInitializationProvider =
    FutureProvider<ControllerCatalogInitializationResult>((ref) async {
      final storageEpoch = ref.watch(userStorageEpochProvider);
      final retryGate = ref.read(mioControllerCatalogRetryGateProvider);
      late final UserStorageService storage;
      try {
        storage = await _awaitUserStorage(ref);
      } catch (error, stackTrace) {
        AppLogger().error(
          '[MioControllerCatalog] user storage unavailable '
          '(storageEpoch=$storageEpoch)',
          error: error,
          stackTrace: stackTrace,
        );
        return _initializationFailure(
          retryGate: retryGate,
          storageEpoch: storageEpoch,
          code:
              ControllerCatalogInitializationFailureCode.userStorageUnavailable,
          phase: ControllerCatalogInitializationPhase.awaitingUserStorage,
          diagnostics: [error],
        );
      }
      try {
        final lifecycle = ref.read(sessionLifecycleProvider);
        final outcome = await storage.writeCoordinator.run(
          'controller.catalog.initialize.mio',
          () => ref
              .read(mioControllerCatalogInitializationCoordinatorProvider)
              .initialize(
                ControllerCatalogInitializationRequest(
                  lease: lifecycle.requireActiveLease(),
                  storageEpoch: storageEpoch,
                ),
              ),
        );
        return _mapControllerCatalogInitializationOutcome(
          outcome: outcome,
          retryGate: retryGate,
          storageEpoch: storageEpoch,
        );
      } catch (error, stackTrace) {
        AppLogger().error(
          '[MioControllerCatalog] unexpected initialization failure '
          '(storageEpoch=$storageEpoch)',
          error: error,
          stackTrace: stackTrace,
        );
        return _initializationFailure(
          retryGate: retryGate,
          storageEpoch: storageEpoch,
          code: ControllerCatalogInitializationFailureCode.unexpected,
          phase: ControllerCatalogInitializationPhase.resolvingAuthority,
          diagnostics: [error],
        );
      }
    });

ControllerCatalogInitializationResult
_mapControllerCatalogInitializationOutcome({
  required ControllerCatalogInitializationOutcome outcome,
  required ControllerCatalogRetryGate retryGate,
  required int storageEpoch,
}) {
  if (outcome is ControllerCatalogInitializationSuccess) {
    retryGate.recordSuccess(storageEpoch);
    return ControllerCatalogInitializationSucceeded(
      authoritySource: outcome.authoritySource,
      authorityRevision: outcome.authorityRevision,
      authorityHash: outcome.authorityHash,
      readRefreshRevision: outcome.readRefreshRevision,
    );
  }

  final failure = outcome as ControllerCatalogInitializationFailure;
  final mapped = switch (failure.kind) {
    ControllerCatalogInitializationFailureKind.authorityUnavailable => (
      ControllerCatalogInitializationFailureCode.authorityUnavailable,
      ControllerCatalogInitializationPhase.resolvingAuthority,
    ),
    ControllerCatalogInitializationFailureKind.invalidAuthority => (
      ControllerCatalogInitializationFailureCode.invalidAuthority,
      ControllerCatalogInitializationPhase.validatingAuthority,
    ),
    ControllerCatalogInitializationFailureKind.storageFailure => (
      ControllerCatalogInitializationFailureCode.configurationRepairFailed,
      ControllerCatalogInitializationPhase.repairingConfiguration,
    ),
    ControllerCatalogInitializationFailureKind.readRefreshPublicationFailure =>
      (
        ControllerCatalogInitializationFailureCode.readRefreshPublicationFailed,
        ControllerCatalogInitializationPhase.publishingReadRefresh,
      ),
    ControllerCatalogInitializationFailureKind.staleSession => null,
  };
  if (mapped == null) return const ControllerCatalogInitializationStale();

  return _initializationFailure(
    retryGate: retryGate,
    storageEpoch: storageEpoch,
    code: mapped.$1,
    phase: mapped.$2,
    diagnostics: failure.diagnostics,
  );
}

ControllerCatalogInitializationFailed _initializationFailure({
  required ControllerCatalogRetryGate retryGate,
  required int storageEpoch,
  required ControllerCatalogInitializationFailureCode code,
  required ControllerCatalogInitializationPhase phase,
  Iterable<Object> diagnostics = const [],
}) {
  retryGate.recordFailure(storageEpoch, code);
  return ControllerCatalogInitializationFailed(
    code: code,
    phase: phase,
    diagnostics: diagnostics,
  );
}

Future<UserStorageService> _awaitUserStorage(Ref ref) {
  final current = ref.read(userStorageNotifierProvider);
  if (current.hasValue) {
    return Future<UserStorageService>.value(current.requireValue);
  }
  if (current.hasError) {
    return Future<UserStorageService>.error(
      current.error!,
      current.stackTrace!,
    );
  }

  final completer = Completer<UserStorageService>();
  final subscription = ref.listen<AsyncValue<UserStorageService>>(
    userStorageNotifierProvider,
    (_, next) {
      if (next.hasValue && !completer.isCompleted) {
        completer.complete(next.requireValue);
      } else if (next.hasError && !completer.isCompleted) {
        completer.completeError(next.error!, next.stackTrace!);
      }
    },
  );
  ref.onDispose(subscription.close);
  return completer.future;
}

class _NoRemoteOfficialCatalogCacheStore implements OfficialCatalogCacheStore {
  const _NoRemoteOfficialCatalogCacheStore();

  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() async => null;
}

/// Starts waveform-config sync only after both account-session and its
/// user-scoped storage are ready.  In particular, this provider must not read
/// [controllerRepositoryProvider] while storage is still loading: auth is
/// allowed to become active before database initialization completes.
final waveformConfigSyncLauncherProvider = Provider<WaveformConfigSyncLauncher>(
  (ref) {
    final launcher = WaveformConfigSyncLauncher(
      lifecycle: ref.read(sessionLifecycleProvider),
      isStorageReadyFor:
          (userId) =>
              ref.read(userStorageNotifierProvider).valueOrNull?.userId ==
              userId,
      startCoordinator: () async {
        await startWaveformConfigSyncAfterCatalogInitialization(
          initialization: ref.read(
            controllerCatalogInitializationProvider.future,
          ),
          startCoordinator:
              () =>
                  ref
                      .read(waveformConfigSyncCoordinatorProvider)
                      .startForActiveSession(),
        );
      },
      retryPendingUploads:
          () =>
              ref
                  .read(waveformConfigSyncCoordinatorProvider)
                  .retryPendingLocalUploads(),
      networkAvailable:
          ref.read(networkAvailabilityServiceProvider).onNetworkAvailable,
    );

    ref.listen<AsyncValue<UserStorageService>>(
      userStorageNotifierProvider,
      (_, __) => launcher.startIfReady(),
    );
    ref.onDispose(launcher.dispose);
    launcher.startIfReady();
    return launcher;
  },
);

/// Starts the non-blocking remote check only after the current user database
/// successfully finished controller catalog initialization. A failed or stale
/// result is handled by the initialization/retry UI and does not start sync.
Future<void> startWaveformConfigSyncAfterCatalogInitialization({
  required Future<ControllerCatalogInitializationResult> initialization,
  required Future<void> Function() startCoordinator,
}) async {
  final result = await initialization;
  if (result is! ControllerCatalogInitializationSucceeded) return;
  await startCoordinator();
}

/// Shared editing guard for nested waveform editor routes.
final waveformConfigEditingSessionProvider =
    Provider<WaveformConfigEditingSession>((ref) {
      final session = WaveformConfigEditingSession();
      ref.onDispose(session.dispose);
      return session;
    });

/// Page-local policy is isolated behind a provider so widget tests can model
/// foreground and modal-blocking transitions without platform channels.
final controllerSyncPresentationGateProvider =
    Provider<ControllerSyncPresentationGate>(
      (ref) => ControllerSyncPresentationGate(),
    );

@riverpod
Future<List<Waveform>> waveforms(Ref ref) async {
  ref.watch(controllerConfigurationReadRefreshProvider);
  final initialization = await ref.watch(
    controllerCatalogInitializationProvider.future,
  );
  _requireSuccessfulCatalogInitialization(initialization);
  return ref.read(controllerRepositoryProvider).getAllWaveforms();
}

/// Reads configuration from the repository and initialization pipeline of one
/// product scope. The waveform model is shared; the scope is the isolation
/// boundary for rows, catalog initialization and supported channels.
final waveformsForScopeProvider = FutureProvider.autoDispose
    .family<List<Waveform>, ConfigurationScope>((ref, scope) async {
      ref.watch(controllerConfigurationReadRefreshProvider);
      final initialization = await _catalogInitializationForScope(ref, scope);
      _requireSuccessfulCatalogInitialization(initialization);
      return ref
          .read(controllerRepositoryForScopeProvider(scope))
          .getAllWaveforms();
    });

/// Sync waveform presets from remote API, then refresh local provider.
/// Returns true if remote sync succeeded, false if fell back to local.
Future<bool> syncWaveformsFromRemote(Ref ref) async {
  final apiClient = ref.read(apiClientProvider);
  final repository = ref.read(controllerRepositoryProvider);
  var anyChannelSynced = false;

  Future<void> syncChannel({
    required WaveformChannel channel,
    required String endpoint,
  }) async {
    var channelSynced = false;
    try {
      final response = await apiClient.get(
        endpoint,
        queryParameters: {'scope': ConfigurationScope.omaoOne.storageCode},
      );
      if (_remoteConfigurationScope(response) != ConfigurationScope.omaoOne) {
        throw const FormatException('Remote configuration scope is invalid');
      }
      channelSynced = await repository.syncChannelConfigFromRemoteResponse(
        channel,
        response,
      );
      if (channelSynced) anyChannelSynced = true;
    } catch (e) {
      AppLogger().debug(
        '[WaveformSync] ${channel.name} remote fetch failed: $e',
      );
    }
    if (!channelSynced) {
      await repository.ensureLocalChannelConfig(channel);
    }
  }

  await Future.wait([
    syncChannel(
      channel: WaveformChannel.swing,
      endpoint: ApiEndpoints.querySwing,
    ),
    syncChannel(
      channel: WaveformChannel.vibration,
      endpoint: ApiEndpoints.queryVibration,
    ),
  ]);

  if (anyChannelSynced) {
    ref
        .read(controllerConfigurationReadRefreshProvider.notifier)
        .publishCommittedChange();
  }

  return anyChannelSynced;
}

/// Scope was absent from the original ONE-only response schema. Preserve that
/// compatibility explicitly, but never allow a scope-marked MIO payload into
/// this legacy ONE helper.
ConfigurationScope? _remoteConfigurationScope(Map<String, dynamic> response) {
  final data = response['data'];
  final rawScope = response['scope'] ?? (data is Map ? data['scope'] : null);
  if (rawScope == null) return ConfigurationScope.omaoOne;
  return rawScope is String ? ConfigurationScope.tryParse(rawScope) : null;
}

@riverpod
Future<List<domain.FavoriteSlot>> favoriteSlots(Ref ref) async {
  ref.watch(controllerConfigurationReadRefreshProvider);
  final initialization = await ref.watch(
    controllerCatalogInitializationProvider.future,
  );
  _requireSuccessfulCatalogInitialization(initialization);
  return ref.read(controllerRepositoryProvider).getAllFavoriteSlots();
}

/// Scope-bound counterpart of [favoriteSlotsProvider] for shared editor UI.
final favoriteSlotsForScopeProvider = FutureProvider.autoDispose
    .family<List<domain.FavoriteSlot>, ConfigurationScope>((ref, scope) async {
      ref.watch(controllerConfigurationReadRefreshProvider);
      final initialization = await _catalogInitializationForScope(ref, scope);
      _requireSuccessfulCatalogInitialization(initialization);
      return ref
          .read(controllerRepositoryForScopeProvider(scope))
          .getAllFavoriteSlots();
    });

@riverpod
Future<List<domain.FavoriteSlot>> favoriteSlotsByChannel(
  Ref ref,
  WaveformChannel channel,
) async {
  ref.watch(controllerConfigurationReadRefreshProvider);
  final initialization = await ref.watch(
    controllerCatalogInitializationProvider.future,
  );
  _requireSuccessfulCatalogInitialization(initialization);
  return ref
      .read(controllerRepositoryProvider)
      .getFavoriteSlotsByChannel(channel);
}

/// The one read-model used by every surface that lets a user select a
/// controller preset. Its dependencies already wait for catalog initialization
/// and refresh after committed configuration changes.
final oneControllerPresetCandidatesProvider =
    FutureProvider<ControllerPresetCandidates>((ref) async {
      final initialization = await ref.watch(
        controllerCatalogInitializationProvider.future,
      );
      _requireSuccessfulCatalogInitialization(initialization);
      final waveforms = await ref.watch(waveformsProvider.future);
      final slots = await ref.watch(favoriteSlotsProvider.future);
      return const FavoriteSlotPresetResolver().resolve(
        waveforms: waveforms,
        slots: slots,
      );
    });

void _requireSuccessfulCatalogInitialization(
  ControllerCatalogInitializationResult result,
) {
  if (result is ControllerCatalogInitializationSucceeded ||
      result is ControllerCatalogInitializationFailed &&
          result.code ==
              ControllerCatalogInitializationFailureCode
                  .readRefreshPublicationFailed) {
    return;
  }
  throw ControllerCatalogInitializationReadBlocked(result);
}

Future<ControllerCatalogInitializationResult> _catalogInitializationForScope(
  Ref ref,
  ConfigurationScope scope,
) => switch (scope) {
  ConfigurationScope.omaoOne => ref.watch(
    controllerCatalogInitializationProvider.future,
  ),
  ConfigurationScope.omaoMio => ref.watch(
    mioControllerCatalogInitializationProvider.future,
  ),
};

/// The sole Controller waveform scheduler.
///
/// It owns timing/interpolation globally, while a Device-granted preset
/// participant binds it to exactly one target/session output at a time.
@riverpod
WaveformPlayerService waveformPlayerService(Ref ref) {
  ref.keepAlive();

  final service = WaveformPlayerService(
    playbackRegistry: ref.watch(waveformPlaybackRegistryProvider),
  );
  ref.onDispose(service.dispose);
  return service;
}

/// Controller's Feature-owned holder for one short-lived preset grant.
/// It binds the existing waveform scheduler only after Device authorizes the
/// selected exact target; neither Controller nor the scheduler sees a BLE
/// port or connection lease.
enum PresetControlStatus {
  idle,
  requesting,
  granted,
  preempted,
  rejected,
  unavailable,
}

/// Read-only UI projection for one Controller product's preset source.
/// Desired waveform strengths remain in the existing Controller UI state;
/// this object answers only whether Device has authorized their output.
class PresetControlState {
  const PresetControlState({
    this.target,
    this.status = PresetControlStatus.idle,
    this.grantId,
    this.rejectionReason,
  });

  final DeviceSignalControlTarget? target;
  final PresetControlStatus status;
  final DeviceOutputGrantId? grantId;
  final DeviceOutputRejectionReason? rejectionReason;

  bool get isAuthorized =>
      status == PresetControlStatus.granted && grantId != null;
}

class ControllerPresetOutputControl {
  ControllerPresetOutputControl({
    required DeviceControlActions actions,
    required DeviceTargetAvailability Function() targetAvailability,
    required WaveformPlayerService player,
    void Function(PresetControlState)? onStateChanged,
  }) : _actions = actions,
       _targetAvailability = targetAvailability,
       _player = player,
       _onStateChanged = onStateChanged;

  final DeviceControlActions _actions;
  final DeviceTargetAvailability Function() _targetAvailability;
  final WaveformPlayerService _player;
  final void Function(PresetControlState)? _onStateChanged;
  DeviceOutputGrant? _grant;
  DeviceOutputRequest? _request;
  DeviceSignalControlTarget? _requestTarget;
  String? _requestId;
  StreamSubscription<DeviceOutputControlState>? _stateSubscription;
  Future<bool>? _enabling;
  DeviceSignalControlTarget? _enablingTarget;
  var _outputGeneration = 0;

  void _publishState(PresetControlState state) => _onStateChanged?.call(state);

  Future<bool> setEnabled(bool enabled) {
    if (!enabled) return _disable();
    final availability = _targetAvailability();
    if (availability is! DeviceTargetAvailable) return Future.value(false);
    final inFlight = _enabling;
    if (inFlight != null && _enablingTarget == availability.target) {
      return inFlight;
    }
    _outputGeneration++;
    final generation = _outputGeneration;
    final task = _enable(availability.target, generation);
    _enabling = task;
    _enablingTarget = availability.target;
    task.whenComplete(() {
      if (identical(_enabling, task)) {
        _enabling = null;
        _enablingTarget = null;
      }
    });
    return task;
  }

  Future<bool> _disable() async {
    _outputGeneration++;
    final request = _request;
    _request = null;
    _requestTarget = null;
    _requestId = null;
    await _stopObservingOutputState();
    if (request != null) await request.cancel();
    final held = _grant;
    _grant = null;
    _player.detachOutputForManagedRelease();
    _publishState(const PresetControlState());
    if (held != null) {
      AppLogger().debug(
        '[ControllerOutput] release held grant '
        'target=${held.target.key} grant=${identityHashCode(held.id)}',
      );
      await _actions.releaseOutput(held);
    }
    return true;
  }

  Future<bool> _enable(DeviceSignalControlTarget target, int generation) async {
    final held = _grant;
    if (held != null && held.target == target) {
      if (!_player.isBoundTo(target)) {
        AppLogger().warning(
          '[ControllerOutput] discard detached held grant '
          'target=${target.key} grant=${identityHashCode(held.id)}',
        );
        _grant = null;
        await _actions.releaseOutput(held);
      } else {
        AppLogger().warning(
          '[ControllerOutput] reuse held grant '
          'target=${target.key} grant=${identityHashCode(held.id)} '
          'playerTarget=${_player.target?.key} playerPlaying=${_player.isPlaying}',
        );
        return true;
      }
    }
    final previous = _grant;
    if (previous != null) {
      _grant = null;
      _player.detachOutputForManagedRelease();
      AppLogger().debug(
        '[ControllerOutput] replace held grant '
        'previousTarget=${previous.target.key} previousGrant=${identityHashCode(previous.id)} '
        'nextTarget=${target.key}',
      );
      await _actions.releaseOutput(previous);
    }
    if (_requestTarget != null && _requestTarget != target) {
      final staleRequest = _request;
      _request = null;
      _requestTarget = null;
      if (staleRequest != null) await staleRequest.cancel();
    }
    final request =
        _requestTarget == target && _request != null
            ? _request!
            : _actions.requestOutput(
              logicalDeviceId: target.logicalDeviceId,
              connectionSessionId: target.connectionSessionId,
              owner: DeviceOutputOwner.preset,
              requestId: _requestId ??= 'preset-${identityHashCode(this)}',
            );
    _request = request;
    _requestTarget = target;
    _publishState(
      PresetControlState(
        target: target,
        status: PresetControlStatus.requesting,
      ),
    );
    final result = await request.result;
    if (result is! DeviceOutputGranted) {
      final reason =
          result is DeviceOutputRejected ? result.reason.name : 'unknown';
      AppLogger().warning(
        '[ControllerOutput] acquire rejected '
        'target=${target.key} reason=$reason',
      );
      _publishState(
        PresetControlState(
          target: target,
          status:
              result is DeviceOutputRejected &&
                      result.reason ==
                          DeviceOutputRejectionReason.targetUnavailable
                  ? PresetControlStatus.unavailable
                  : PresetControlStatus.rejected,
          rejectionReason:
              result is DeviceOutputRejected ? result.reason : null,
        ),
      );
      return false;
    }
    if (generation != _outputGeneration) {
      await _actions.releaseOutput(result.grant);
      return false;
    }
    _grant = result.grant;
    AppLogger().debug(
      '[ControllerOutput] acquire granted '
      'target=${result.grant.target.key} '
      'grant=${identityHashCode(result.grant.id)}',
    );
    _player.bindOutput(result.grant.output, target: result.grant.target);
    _observeOutputState(result.grant);
    _publishState(
      PresetControlState(
        target: result.grant.target,
        status: PresetControlStatus.granted,
        grantId: result.grant.id,
      ),
    );
    return true;
  }

  void _observeOutputState(DeviceOutputGrant grant) {
    unawaited(_stopObservingOutputState());
    _stateSubscription = _actions
        .watchOutputState(
          logicalDeviceId: grant.target.logicalDeviceId,
          connectionSessionId: grant.target.connectionSessionId,
        )
        .listen((state) {
          // Cancellation is asynchronous. An event from a just-replaced
          // exact-session subscription must never revoke the newer grant.
          if (!identical(_grant?.id, grant.id)) return;
          _publishState(
            PresetControlState(
              target: grant.target,
              status:
                  state.isActive(grant)
                      ? PresetControlStatus.granted
                      : state.status == DeviceOutputControlStatus.unavailable
                      ? PresetControlStatus.unavailable
                      : PresetControlStatus.preempted,
              grantId: grant.id,
            ),
          );
          handleOutputState(state);
        });
  }

  Future<void> _stopObservingOutputState() async {
    final subscription = _stateSubscription;
    _stateSubscription = null;
    if (subscription != null) await subscription.cancel();
  }

  /// Called from the Device control-state subscription owned by the Feature.
  /// A revoked grant must not survive merely because its target object happens
  /// to compare equal to a subsequently selected target.
  void handleOutputState(DeviceOutputControlState? state) {
    final held = _grant;
    // A temporary target-availability change is not itself a revocation for a
    // held exact-session grant.  Only this coordinator's concrete Device
    // snapshot can withdraw its grant during a hand-off.
    if (held == null || state == null || state.isActive(held)) return;
    _outputGeneration++;
    _grant = null;
    _request = null;
    _requestTarget = null;
    _requestId = null;
    AppLogger().warning(
      '[ControllerOutput] held grant revoked '
      'target=${held.target.key} grant=${identityHashCode(held.id)} '
      'state=${state.status.name}',
    );
    _player.detachOutputForManagedRelease();
    _publishState(
      PresetControlState(
        target: held.target,
        status:
            state.status == DeviceOutputControlStatus.unavailable
                ? PresetControlStatus.unavailable
                : PresetControlStatus.preempted,
        grantId: held.id,
      ),
    );
    unawaited(_stopObservingOutputState());
  }

  void update({
    Waveform? swingWaveform,
    Waveform? vibrationWaveform,
    required int swingIntensity,
    required int vibrationIntensity,
  }) => _player.update(
    swingWaveform: swingWaveform,
    vibrationWaveform: vibrationWaveform,
    swingIntensity: swingIntensity,
    vibrationIntensity: vibrationIntensity,
  );

  void stop() => _player.stop();
}

class ControllerSelectedDeviceContext {
  const ControllerSelectedDeviceContext({
    required this.logicalDeviceId,
    required this.runtime,
    required this.target,
    required this.context,
  });

  final String? logicalDeviceId;
  final DeviceRuntimeSnapshot? runtime;
  final DeviceTargetAvailability target;
  final AsyncValue<DeviceContext>? context;

  int? get connectionSessionId => runtime?.connectionSessionId;
  bool get hasSelection => logicalDeviceId != null;
  DeviceContextAvailable? get _availableContext => switch (context
      ?.valueOrNull) {
    final DeviceContextAvailable value => value,
    _ => null,
  };
  OmaoProductId? get product => _availableContext?.product ?? runtime?.product;
  DeviceCapability? get capability => _availableContext?.capability;
  ConfigurationScope? get configurationScope =>
      _availableContext?.configurationScope;
  bool get isOutputAvailable => target is DeviceTargetAvailable;
  bool supportsChannel(WaveformChannel channel) =>
      capability?.supportsChannel(channel) ?? false;
  bool isProduct(OmaoProductId expected) => product == expected;
}

/// Resolves the exact ready Device session owned by a Controller product page.
///
/// Product connection policy currently permits one live connection per product,
/// so this remains an unambiguous page-to-device mapping.  Crucially it is not
/// a mutable selection: ONE and MIO pages each observe and operate their own
/// Device target at the same time.
final controllerProductDeviceContextProvider =
    Provider.family<ControllerSelectedDeviceContext, OmaoProductId>((
      ref,
      product,
    ) {
      final matches = ref
          .watch(deviceConnectionRuntimeCatalogProvider)
          .devices
          .where((device) => device.product == product)
          .toList(growable: false);
      final runtime = matches.length == 1 ? matches.single : null;
      final logicalDeviceId = runtime?.logicalDeviceId;
      return ControllerSelectedDeviceContext(
        logicalDeviceId: logicalDeviceId,
        runtime: runtime,
        target:
            logicalDeviceId == null
                ? const DeviceTargetUnavailable(
                  DeviceTargetUnavailableReason.deviceMissing,
                )
                : ref.watch(deviceTargetProvider(logicalDeviceId)),
        context:
            logicalDeviceId == null
                ? null
                : ref.watch(deviceContextProvider(logicalDeviceId)),
      );
    });

/// Feature source state consumed by preset UI. It contains only this source's
/// authorization result, never another source's raw Device ownership state.
final controllerPresetControlStateProvider =
    StateProvider.family<PresetControlState, OmaoProductId>(
      (_, _) => const PresetControlState(),
    );

/// Each output target needs an isolated timing scheduler. Sharing a scheduler
/// would make the latest Controller page silently rebind and stop another
/// connected device's output.
final waveformPlayerServiceForProductProvider =
    Provider.family<WaveformPlayerService, OmaoProductId>((ref, product) {
      final service = WaveformPlayerService(
        playbackRegistry: ref.watch(waveformPlaybackRegistryProvider),
      );
      ref.onDispose(service.dispose);
      return service;
    });

final controllerPresetOutputControlForProductProvider = Provider.family<
  ControllerPresetOutputControl,
  OmaoProductId
>((ref, product) {
  var disposed = false;
  final control = ControllerPresetOutputControl(
    actions: ref.watch(deviceControlActionsProvider),
    targetAvailability:
        () => ref.read(controllerProductDeviceContextProvider(product)).target,
    player: ref.watch(waveformPlayerServiceForProductProvider(product)),
    onStateChanged: (state) {
      if (disposed) return;
      ref.read(controllerPresetControlStateProvider(product).notifier).state =
          state;
    },
  );
  ref.onDispose(() {
    disposed = true;
    unawaited(control.setEnabled(false));
  });
  return control;
});

/// Keeps Controller's business-wide preset intent separate from either
/// product notifier's Riverpod dependency graph.  It only fans that intent
/// out to the existing per-product output components; Device still arbitrates
/// each exact target independently.
class ControllerPresetOutputScope {
  ControllerPresetOutputScope(this._ref);

  final Ref _ref;
  OneControllerUiState _one = const OneControllerUiState();
  MioControllerUiState _mio = const MioControllerUiState();

  void synchronizeOne(OneControllerUiState state) {
    _one = state;
    _synchronize();
  }

  void synchronizeMio(MioControllerUiState state) {
    _mio = state;
    _synchronize();
  }

  void _synchronize() {
    final enabled =
        _one.swingIntensity > 0 ||
        _one.vibrationIntensity > 0 ||
        _mio.intensity > 0;

    for (final product in OmaoProductId.values) {
      final output = _ref.read(
        controllerPresetOutputControlForProductProvider(product),
      );
      if (!enabled) {
        unawaited(output.setEnabled(false));
        continue;
      }
      final selected = _ref.read(
        controllerProductDeviceContextProvider(product),
      );
      if (selected.isOutputAvailable) {
        unawaited(output.setEnabled(true));
      }
    }
  }
}

final controllerPresetOutputScopeProvider =
    Provider<ControllerPresetOutputScope>(ControllerPresetOutputScope.new);

/// Controller's control boundary is bound to the Controller-selected exact
/// Device session. It must not fall back to Device's retired global target.
@riverpod
class OneControllerStateNotifier extends _$OneControllerStateNotifier {
  var _wasConnectedInCurrentFlow = false;
  String? _logicalDeviceId;
  int? _connectionSessionId;
  var _disposed = false;

  @override
  OneControllerUiState build() {
    ref.keepAlive();
    _disposed = false;
    ref.onDispose(() => _disposed = true);

    final initialTarget = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
    );
    _wasConnectedInCurrentFlow = initialTarget.isOutputAvailable;
    _logicalDeviceId = initialTarget.logicalDeviceId;
    _connectionSessionId = initialTarget.connectionSessionId;
    ref.listen<
      ControllerSelectedDeviceContext
    >(controllerProductDeviceContextProvider(OmaoProductId.omaoOne), (
      previous,
      next,
    ) {
      _deferProviderReaction(() {
        final previousId = previous?.logicalDeviceId;
        final nextId = next.logicalDeviceId;
        final previousSession = previous?.connectionSessionId;
        final nextSession = next.connectionSessionId;
        if (previous != null &&
            (previousId != nextId ||
                previousId != null && previousSession != nextSession)) {
          // Changing the page selection to another product is not a physical
          // ONE disconnect. Its target-local participant keeps scheduling until
          // that exact session is revoked; stopping it here used to make the
          // selected device silently steal output from an already-running one.
          final previousStillConnected =
              previousId != null &&
              ref
                      .read(deviceRuntimeProvider(previousId))
                      ?.connectionSessionId ==
                  previousSession;
          if (previous.isProduct(OmaoProductId.omaoOne) &&
              (next.isProduct(OmaoProductId.omaoOne) ||
                  !previousStillConnected)) {
            _onDisconnected();
          }
          if (next.isProduct(OmaoProductId.omaoOne)) {
            _logicalDeviceId = next.logicalDeviceId;
            _connectionSessionId = next.connectionSessionId;
            state = state.copyWith(
              logicalDeviceId: next.logicalDeviceId,
              connectionSessionId: next.connectionSessionId,
            );
            _deferProviderReaction(_syncDefaultSelections);
          } else {
            _logicalDeviceId = null;
            _connectionSessionId = null;
            state = state.copyWith(
              logicalDeviceId: null,
              connectionSessionId: null,
            );
          }
          _wasConnectedInCurrentFlow = next.isOutputAvailable;
          return;
        }
        if (next.isOutputAvailable) {
          _wasConnectedInCurrentFlow = true;
          return;
        }
        if (_wasConnectedInCurrentFlow) {
          _wasConnectedInCurrentFlow = false;
          _onDisconnected();
        }
      });
    });

    ref.listen<AsyncValue<ControllerPresetCandidates>>(
      oneControllerPresetCandidatesProvider,
      (_, __) => _deferProviderReaction(_syncDefaultSelections),
    );
    ref.listen<PresetControlState>(
      controllerPresetControlStateProvider(OmaoProductId.omaoOne),
      (previous, next) => _deferProviderReaction(
        () => _handleOutputStateChanged(previous, next),
      ),
    );
    Future.microtask(_syncDefaultSelections);

    return OneControllerUiState(
      logicalDeviceId: initialTarget.logicalDeviceId,
      connectionSessionId: initialTarget.connectionSessionId,
    );
  }

  void _deferProviderReaction(void Function() reaction) {
    Future.microtask(() {
      if (!_disposed) reaction();
    });
  }

  void _syncDefaultSelections() {
    if (!_currentTargetUsesOneConfiguration) return;
    final candidates =
        ref.read(oneControllerPresetCandidatesProvider).valueOrNull;
    if (candidates == null) {
      return;
    }

    final nextSwingWaveform = _resolveCurrentOrDefaultWaveform(
      channel: WaveformChannel.swing,
      currentWaveform: state.selectedSwingWaveform,
      candidates: candidates.swing,
    );
    final nextVibrationWaveform = _resolveCurrentOrDefaultWaveform(
      channel: WaveformChannel.vibration,
      currentWaveform: state.selectedVibrationWaveform,
      candidates: candidates.vibration,
    );

    final shouldClearIntensities =
        nextSwingWaveform == null || nextVibrationWaveform == null;
    final didChange =
        nextSwingWaveform?.id != state.selectedSwingWaveform?.id ||
        nextVibrationWaveform?.id != state.selectedVibrationWaveform?.id ||
        (shouldClearIntensities &&
            (state.swingIntensity != 0 || state.vibrationIntensity != 0));
    if (!didChange) {
      return;
    }

    AppLogger().debug(
      'OneControllerStateNotifier: sync defaults '
      'swing=${nextSwingWaveform?.name} '
      'vibration=${nextVibrationWaveform?.name}',
    );

    state = OneControllerUiState(
      logicalDeviceId: state.logicalDeviceId,
      connectionSessionId: state.connectionSessionId,
      selectedPage: state.selectedPage,
      lastSelectedPage: state.lastSelectedPage,
      selectedSwingWaveform: nextSwingWaveform,
      selectedVibrationWaveform: nextVibrationWaveform,
      swingIntensity: shouldClearIntensities ? 0 : state.swingIntensity,
      vibrationIntensity: shouldClearIntensities ? 0 : state.vibrationIntensity,
    );
    _updatePlayer();
  }

  Waveform? _resolveCurrentOrDefaultWaveform({
    required WaveformChannel channel,
    required Waveform? currentWaveform,
    required List<Waveform> candidates,
  }) {
    if (currentWaveform != null) {
      final currentInChannel =
          candidates
              .where(
                (waveform) =>
                    waveform.id == currentWaveform.id &&
                    waveform.channel == channel,
              )
              .firstOrNull;
      if (currentInChannel != null) {
        return currentInChannel;
      }
    }

    return candidates.firstOrNull;
  }

  bool selectPage(
    int page, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (page < 0 ||
        !_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    state = state.copyWith(selectedPage: page);
    return true;
  }

  bool selectSwingWaveform(
    Waveform waveform, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (!_currentTargetUsesOneConfiguration ||
        !_supportsChannel(WaveformChannel.swing) ||
        !_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    AppLogger().debug(
      'OneControllerStateNotifier: select swing waveform '
      'id=${waveform.id} name=${waveform.name}',
    );
    state = state.copyWith(
      selectedSwingWaveform: waveform,
      lastSelectedPage: state.selectedPage,
    );
    _updatePlayer();
    return true;
  }

  bool selectVibrationWaveform(
    Waveform waveform, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (!_currentTargetUsesOneConfiguration ||
        !_supportsChannel(WaveformChannel.vibration) ||
        !_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    AppLogger().debug(
      'OneControllerStateNotifier: select vibration waveform '
      'id=${waveform.id} name=${waveform.name}',
    );
    state = state.copyWith(
      selectedVibrationWaveform: waveform,
      lastSelectedPage: state.selectedPage,
    );
    _updatePlayer();
    return true;
  }

  /// Atomically applies the two presets chosen by a surface outside the
  /// controller feature (currently the Resonance preset sheet).
  ///
  /// The input is deliberately treated as an intent, not as trusted waveform
  /// data. The final pair must still be present in the current shared
  /// candidate read-model. This prevents a sheet kept open across a catalog
  /// refresh from restoring a removed, cross-channel, or otherwise invalid
  /// waveform into controller playback state.
  ControllerPresetSelectionApplyResult applyPresetSelection({
    required Waveform? swing,
    required Waveform? vibration,
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (!_currentTargetUsesOneConfiguration ||
        !_supportsChannel(WaveformChannel.swing) ||
        !_supportsChannel(WaveformChannel.vibration) ||
        !_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return ControllerPresetSelectionApplyResult.candidatesUnavailable;
    }
    final candidates =
        ref.read(oneControllerPresetCandidatesProvider).valueOrNull;
    if (candidates == null) {
      return ControllerPresetSelectionApplyResult.candidatesUnavailable;
    }

    final resolvedSwing = _resolveCandidateSelection(
      requested: swing,
      candidates: candidates.swing,
    );
    final resolvedVibration = _resolveCandidateSelection(
      requested: vibration,
      candidates: candidates.vibration,
    );
    if (resolvedSwing == null || resolvedVibration == null) {
      return ControllerPresetSelectionApplyResult.invalidSelection;
    }

    state = state.copyWith(
      selectedSwingWaveform: resolvedSwing,
      selectedVibrationWaveform: resolvedVibration,
      lastSelectedPage: state.selectedPage,
    );
    _updatePlayer();
    return ControllerPresetSelectionApplyResult.applied;
  }

  Waveform? _resolveCandidateSelection({
    required Waveform? requested,
    required List<Waveform> candidates,
  }) {
    if (requested == null) return null;
    return candidates
        .where(
          (candidate) =>
              candidate.id == requested.id &&
              candidate.channel == requested.channel,
        )
        .firstOrNull;
  }

  bool setSwingIntensity(
    int value, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (!_currentTargetUsesOneConfiguration ||
        !_supportsChannel(WaveformChannel.swing) ||
        value > 0 && !_currentTargetCanOutput ||
        !_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    AppLogger().debug('OneControllerStateNotifier: set swing intensity=$value');
    final nextState = state.copyWith(swingIntensity: value);
    // Preset mode owns the shared output lease for both ONE motors.  Turning
    // one channel down must not release that lease while the other channel is
    // still active, otherwise Device safety-stops both motors even though the
    // UI continues to show the untouched channel as enabled.
    state = nextState;
    _requestPresetMode();
    _updatePlayer();
    return true;
  }

  bool setVibrationIntensity(
    int value, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (!_currentTargetUsesOneConfiguration ||
        !_supportsChannel(WaveformChannel.vibration) ||
        value > 0 && !_currentTargetCanOutput ||
        !_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    AppLogger().debug(
      'OneControllerStateNotifier: set vibration intensity=$value',
    );
    final nextState = state.copyWith(vibrationIntensity: value);
    // See [setSwingIntensity]: mode transitions are based on the combined
    // dual-motor state, never on the channel currently being edited.
    state = nextState;
    _requestPresetMode();
    _updatePlayer();
    return true;
  }

  bool resetIntensities({String? logicalDeviceId, int? connectionSessionId}) {
    if (!_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    state = state.copyWith(swingIntensity: 0, vibrationIntensity: 0);
    _requestPresetMode();
    ref
        .read(
          controllerPresetOutputControlForProductProvider(
            OmaoProductId.omaoOne,
          ),
        )
        .stop();
    unawaited(
      ref
          .read(waveformUsageLogServiceProvider)
          .syncState(
            swingWaveform: state.selectedSwingWaveform,
            swingIntensity: state.swingIntensity,
            vibrationWaveform: state.selectedVibrationWaveform,
            vibrationIntensity: state.vibrationIntensity,
          ),
    );
    return true;
  }

  /// Stops Controller preset output before Resonance takes the same target.
  ///
  /// Unlike [resetIntensities], this is not a user Controller action and must
  /// not create usage-log work. The returned future completes only after the
  /// Device control boundary has released the preset grant and completed its
  /// safety stop, so the caller can safely acquire a resonance grant next.
  Future<void> handOffToSynchronousResonance() async {
    AppLogger().info(
      '[Output-Handoff] controller preset release requested product=omao_one',
    );
    state = state.copyWith(swingIntensity: 0, vibrationIntensity: 0);
    final output = ref.read(
      controllerPresetOutputControlForProductProvider(OmaoProductId.omaoOne),
    );
    await output.setEnabled(false);
    AppLogger().info(
      '[Output-Handoff] controller preset release completed product=omao_one',
    );
  }

  bool clearForTargetSession({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    if (!_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    _onDisconnected();
    return true;
  }

  void _updatePlayer() {
    if (!_currentTargetUsesOneConfiguration) {
      ref
          .read(
            controllerPresetOutputControlForProductProvider(
              OmaoProductId.omaoOne,
            ),
          )
          .stop();
      return;
    }
    AppLogger().debug(
      'OneControllerStateNotifier: update player '
      'swingWaveform=${state.selectedSwingWaveform?.name} '
      'vibrationWaveform=${state.selectedVibrationWaveform?.name} '
      'swingIntensity=${state.swingIntensity} '
      'vibrationIntensity=${state.vibrationIntensity}',
    );
    ref
        .read(
          controllerPresetOutputControlForProductProvider(
            OmaoProductId.omaoOne,
          ),
        )
        .update(
          swingWaveform: state.selectedSwingWaveform,
          vibrationWaveform: state.selectedVibrationWaveform,
          swingIntensity: state.swingIntensity,
          vibrationIntensity: state.vibrationIntensity,
        );
    unawaited(
      ref
          .read(waveformUsageLogServiceProvider)
          .syncState(
            swingWaveform: state.selectedSwingWaveform,
            swingIntensity: state.swingIntensity,
            vibrationWaveform: state.selectedVibrationWaveform,
            vibrationIntensity: state.vibrationIntensity,
          ),
    );
  }

  /// Applies the shared Controller preset intent after this product's state
  /// has changed. The existing product participants keep their own schedulers,
  /// but acquire/release across the same ready-session scope.
  void _requestPresetMode() {
    // Acquiring a grant synchronously publishes Device's ownership state.
    // This method is called by an input-driven notifier update, while
    // Riverpod can still be traversing that notifier's dependencies. Defer
    // the cross-feature state transition so the output-state listener cannot
    // rebuild the same dependency graph reentrantly.
    _deferProviderReaction(() {
      ref.read(controllerPresetOutputScopeProvider).synchronizeOne(state);
    });
  }

  void _handleOutputStateChanged(
    PresetControlState? previous,
    PresetControlState next,
  ) {
    if (previous == null ||
        previous.target != next.target ||
        !previous.isAuthorized ||
        next.isAuthorized ||
        (state.swingIntensity == 0 && state.vibrationIntensity == 0)) {
      return;
    }
    // A Device revocation is the authoritative hand-off boundary. Clear only
    // Controller intent; never infer a global mode or inspect another target.
    state = state.copyWith(swingIntensity: 0, vibrationIntensity: 0);
    _requestPresetMode();
    ref
        .read(
          controllerPresetOutputControlForProductProvider(
            OmaoProductId.omaoOne,
          ),
        )
        .stop();
  }

  void _onDisconnected() {
    state = state.copyWith(swingIntensity: 0, vibrationIntensity: 0);
    _requestPresetMode();
    ref
        .read(
          controllerPresetOutputControlForProductProvider(
            OmaoProductId.omaoOne,
          ),
        )
        .stop();
    unawaited(
      ref
          .read(waveformUsageLogServiceProvider)
          .syncState(
            swingWaveform: state.selectedSwingWaveform,
            swingIntensity: state.swingIntensity,
            vibrationWaveform: state.selectedVibrationWaveform,
            vibrationIntensity: state.vibrationIntensity,
          ),
    );
  }

  bool _acceptTargetSession(String? logicalDeviceId, int? connectionSessionId) {
    if ((logicalDeviceId == null) != (connectionSessionId == null)) {
      return false;
    }
    if (logicalDeviceId != null &&
        (logicalDeviceId != _logicalDeviceId ||
            connectionSessionId != _connectionSessionId)) {
      return false;
    }
    if (_logicalDeviceId == null || _connectionSessionId == null) return true;
    final target = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
    );
    return target.logicalDeviceId == _logicalDeviceId &&
        target.connectionSessionId == _connectionSessionId;
  }

  // Until MIO has isolated configuration, never play ONE presets on another
  // connected product. No selected device retains the existing offline UI.
  bool get _currentTargetUsesOneConfiguration {
    final selected = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
    );
    return !selected.hasSelection || selected.isProduct(OmaoProductId.omaoOne);
  }

  bool get _currentTargetCanOutput {
    final selected = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
    );
    return !selected.hasSelection || selected.isOutputAvailable;
  }

  bool _supportsChannel(WaveformChannel channel) {
    final selected = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
    );
    // A context may still be loading while the selected target is already
    // known. Preserve the existing offline/editing behavior until capability
    // facts arrive; once present, unsupported channels are rejected here.
    return selected.capability == null || selected.supportsChannel(channel);
  }
}

/// Result of a cross-surface preset selection submission.
///
/// The selection is local controller/playback state only. It never writes
/// waveform configuration, outbox data, or a read-refresh revision.
enum ControllerPresetSelectionApplyResult {
  applied,
  candidatesUnavailable,
  invalidSelection,
}

class OneControllerUiState {
  final String? logicalDeviceId;
  final int? connectionSessionId;
  final int selectedPage;
  final int? lastSelectedPage;
  final Waveform? selectedSwingWaveform;
  final Waveform? selectedVibrationWaveform;
  final int swingIntensity;
  final int vibrationIntensity;

  const OneControllerUiState({
    this.logicalDeviceId,
    this.connectionSessionId,
    this.selectedPage = 0,
    this.lastSelectedPage,
    this.selectedSwingWaveform,
    this.selectedVibrationWaveform,
    this.swingIntensity = 0,
    this.vibrationIntensity = 0,
  });

  OneControllerUiState copyWith({
    Object? logicalDeviceId = _oneStateSentinel,
    Object? connectionSessionId = _oneStateSentinel,
    int? selectedPage,
    int? lastSelectedPage,
    Waveform? selectedSwingWaveform,
    Waveform? selectedVibrationWaveform,
    int? swingIntensity,
    int? vibrationIntensity,
  }) {
    return OneControllerUiState(
      logicalDeviceId:
          identical(logicalDeviceId, _oneStateSentinel)
              ? this.logicalDeviceId
              : logicalDeviceId as String?,
      connectionSessionId:
          identical(connectionSessionId, _oneStateSentinel)
              ? this.connectionSessionId
              : connectionSessionId as int?,
      selectedPage: selectedPage ?? this.selectedPage,
      lastSelectedPage: lastSelectedPage ?? this.lastSelectedPage,
      selectedSwingWaveform:
          selectedSwingWaveform ?? this.selectedSwingWaveform,
      selectedVibrationWaveform:
          selectedVibrationWaveform ?? this.selectedVibrationWaveform,
      swingIntensity: swingIntensity ?? this.swingIntensity,
      vibrationIntensity: vibrationIntensity ?? this.vibrationIntensity,
    );
  }
}

const _oneStateSentinel = Object();

/// Controller runtime state for the MIO single-motor page.
///
/// It is intentionally independent from [OneControllerUiState]: it has no ONE
/// waveform, swing/vibration channel, or player ownership.
class MioControllerUiState {
  const MioControllerUiState({
    this.logicalDeviceId,
    this.connectionSessionId,
    this.isSelectedTarget = false,
    this.selectedPresetId,
    this.intensity = 0,
    this.selectedPage = 0,
  });

  final String? logicalDeviceId;
  final int? connectionSessionId;
  final bool isSelectedTarget;
  final String? selectedPresetId;
  final int intensity;
  final int selectedPage;

  MioControllerUiState copyWith({
    Object? logicalDeviceId = _mioStateSentinel,
    Object? connectionSessionId = _mioStateSentinel,
    bool? isSelectedTarget,
    Object? selectedPresetId = _mioStateSentinel,
    int? intensity,
    int? selectedPage,
  }) => MioControllerUiState(
    logicalDeviceId:
        identical(logicalDeviceId, _mioStateSentinel)
            ? this.logicalDeviceId
            : logicalDeviceId as String?,
    connectionSessionId:
        identical(connectionSessionId, _mioStateSentinel)
            ? this.connectionSessionId
            : connectionSessionId as int?,
    isSelectedTarget: isSelectedTarget ?? this.isSelectedTarget,
    selectedPresetId:
        identical(selectedPresetId, _mioStateSentinel)
            ? this.selectedPresetId
            : selectedPresetId as String?,
    intensity: intensity ?? this.intensity,
    selectedPage: selectedPage ?? this.selectedPage,
  );
}

const _mioStateSentinel = Object();

/// The MIO Controller page owns this state independently from the ONE
/// two-channel [oneControllerStateNotifierProvider].
final mioControllerStateNotifierProvider =
    NotifierProvider<MioControllerStateNotifier, MioControllerUiState>(
      MioControllerStateNotifier.new,
    );

class MioControllerStateNotifier extends Notifier<MioControllerUiState> {
  var _disposed = false;

  @override
  MioControllerUiState build() {
    ref.keepAlive();
    _disposed = false;
    final initialSelected = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoMio),
    );
    ref.listen<ControllerSelectedDeviceContext>(
      controllerProductDeviceContextProvider(OmaoProductId.omaoMio),
      (_, next) {
        _deferProviderReaction(() => _syncSelectedTarget(next));
      },
    );
    ref.listen<AsyncValue<MioControllerPresetCandidates>>(
      mioControllerPresetCandidatesProvider,
      (_, next) {
        // Loading/error is not an empty committed MIO catalog. Treating it as
        // one clears the in-memory selection and makes the next successful
        // read fall back to its first slot.
        final candidates = next.valueOrNull;
        if (candidates == null) return;
        _deferProviderReaction(() => _syncCandidates(candidates));
      },
    );
    ref.listen<PresetControlState>(
      controllerPresetControlStateProvider(OmaoProductId.omaoMio),
      (previous, next) => _deferProviderReaction(
        () => _handleOutputStateChanged(previous, next),
      ),
    );
    final lifecycle = ref.watch(sessionLifecycleProvider);
    final subscription = lifecycle.changes.listen((next) {
      if (!next.isActive) reset();
    });
    ref.onDispose(() {
      _disposed = true;
      subscription.cancel();
    });
    return _stateForSelectedTarget(initialSelected);
  }

  void _deferProviderReaction(void Function() reaction) {
    Future.microtask(() {
      if (!_disposed) reaction();
    });
  }

  bool selectPreset(
    String? presetId, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (!_acceptMioTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    if (!_mioCandidates.contains(presetId)) {
      return false;
    }
    state = state.copyWith(selectedPresetId: presetId);
    _syncOutput();
    return true;
  }

  bool setStrength(
    int intensity, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (!_acceptMioTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    state = state.copyWith(intensity: intensity.clamp(0, 100));
    _requestPresetMode();
    _syncOutput();
    return true;
  }

  /// See [OneControllerStateNotifier.handOffToSynchronousResonance].
  Future<void> handOffToSynchronousResonance() async {
    AppLogger().info(
      '[Output-Handoff] controller preset release requested product=omao_mio',
    );
    state = state.copyWith(intensity: 0);
    final output = ref.read(
      controllerPresetOutputControlForProductProvider(OmaoProductId.omaoMio),
    );
    await output.setEnabled(false);
    AppLogger().info(
      '[Output-Handoff] controller preset release completed product=omao_mio',
    );
  }

  bool selectPage(
    int page, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (page < 0 ||
        !_acceptMioTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    state = state.copyWith(selectedPage: page);
    return true;
  }

  void reset() {
    state = const MioControllerUiState();
    _requestPresetMode();
    ref
        .read(
          controllerPresetOutputControlForProductProvider(
            OmaoProductId.omaoMio,
          ),
        )
        .stop();
  }

  bool clearForTargetSession({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    if (state.logicalDeviceId != logicalDeviceId ||
        state.connectionSessionId != connectionSessionId) {
      return false;
    }
    reset();
    return true;
  }

  void _syncCandidates(MioControllerPresetCandidates candidates) {
    if (candidates.contains(state.selectedPresetId)) return;
    state = state.copyWith(
      selectedPresetId:
          candidates.presets.isEmpty
              ? null
              : MioControllerPresetCandidates.idFor(candidates.presets.first),
      intensity: 0,
    );
    _requestPresetMode();
    _syncOutput();
  }

  void _syncSelectedTarget(ControllerSelectedDeviceContext selected) {
    if (!selected.isProduct(OmaoProductId.omaoMio)) {
      if (state.isSelectedTarget) {
        // Selection changes do not revoke this MIO session. Keep its intent
        // and target-local scheduler alive so it can run alongside ONE.
        state = state.copyWith(isSelectedTarget: false);
      }
      return;
    }
    if (!selected.isOutputAvailable) {
      // Releasing the last strength makes Device's output domain temporarily
      // unavailable while its safety-stop is in flight. The BLE session is
      // still ready in that interval, so this is not a MIO session loss and
      // must not replace the user's selected preset with the default slot.
      if (_isPendingOutputStopForCurrentSession(selected)) {
        state = state.copyWith(isSelectedTarget: false);
        return;
      }
      state = const MioControllerUiState();
      return;
    }
    final isSameSession =
        state.logicalDeviceId == selected.logicalDeviceId &&
        state.connectionSessionId == selected.connectionSessionId;
    if (isSameSession) {
      state = state.copyWith(isSelectedTarget: true);
      _syncOutput();
      return;
    }
    state = MioControllerUiState(
      logicalDeviceId: selected.logicalDeviceId!,
      connectionSessionId: selected.connectionSessionId!,
      isSelectedTarget: true,
      selectedPresetId: _defaultMioPresetId,
    );
    _syncOutput();
  }

  bool _isPendingOutputStopForCurrentSession(
    ControllerSelectedDeviceContext selected,
  ) {
    final runtime = selected.runtime;
    return runtime != null &&
        selected.target is DeviceTargetUnavailable &&
        (selected.target as DeviceTargetUnavailable).reason ==
            DeviceTargetUnavailableReason.outputStopping &&
        runtime.connectionState == DeviceConnectionState.ready &&
        runtime.isOutputAvailable &&
        state.logicalDeviceId == runtime.logicalDeviceId &&
        state.connectionSessionId == runtime.connectionSessionId;
  }

  bool _acceptMioTargetSession(
    String? logicalDeviceId,
    int? connectionSessionId,
  ) {
    if ((logicalDeviceId == null) != (connectionSessionId == null)) {
      return false;
    }
    final currentTarget = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoMio),
    );
    if (logicalDeviceId == null) {
      if (!currentTarget.hasSelection) return state.logicalDeviceId == null;
      return state.logicalDeviceId == currentTarget.logicalDeviceId &&
          state.connectionSessionId == currentTarget.connectionSessionId;
    }
    return state.logicalDeviceId == logicalDeviceId &&
        state.connectionSessionId == connectionSessionId &&
        currentTarget.logicalDeviceId == logicalDeviceId &&
        currentTarget.connectionSessionId == connectionSessionId;
  }

  MioControllerUiState _stateForSelectedTarget(
    ControllerSelectedDeviceContext selected,
  ) {
    if (!selected.isProduct(OmaoProductId.omaoMio) ||
        !selected.isOutputAvailable) {
      return const MioControllerUiState();
    }
    return MioControllerUiState(
      logicalDeviceId: selected.logicalDeviceId!,
      connectionSessionId: selected.connectionSessionId!,
      isSelectedTarget: true,
      selectedPresetId: _defaultMioPresetId,
    );
  }

  void _syncOutput() {
    if (!state.isSelectedTarget) return;
    final preset = ref
        .read(mioControllerPresetCandidatesProvider)
        .valueOrNull
        ?.findById(state.selectedPresetId);
    ref
        .read(
          controllerPresetOutputControlForProductProvider(
            OmaoProductId.omaoMio,
          ),
        )
        .update(
          vibrationWaveform: preset?.waveform,
          swingIntensity: 0,
          vibrationIntensity: state.intensity,
        );
  }

  void _requestPresetMode() {
    // Match ONE's asynchronous control-boundary hand-off. A grant publishes
    // an output-state update, so it must not run inside this notifier's
    // current Riverpod dependency traversal.
    _deferProviderReaction(() {
      ref.read(controllerPresetOutputScopeProvider).synchronizeMio(state);
    });
  }

  void _handleOutputStateChanged(
    PresetControlState? previous,
    PresetControlState next,
  ) {
    if (previous == null ||
        previous.target != next.target ||
        !previous.isAuthorized ||
        next.isAuthorized ||
        state.intensity == 0) {
      return;
    }
    state = state.copyWith(intensity: 0);
    _requestPresetMode();
    ref
        .read(
          controllerPresetOutputControlForProductProvider(
            OmaoProductId.omaoMio,
          ),
        )
        .stop();
  }

  String? get _defaultMioPresetId {
    final candidates = _mioCandidates;
    return candidates.presets.isEmpty
        ? null
        : MioControllerPresetCandidates.idFor(candidates.presets.first);
  }

  MioControllerPresetCandidates get _mioCandidates =>
      ref.read(mioControllerPresetCandidatesProvider).valueOrNull ??
      const MioControllerPresetCandidates();
}
