import 'dart:async';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_lifecycle.dart';
import 'waveform_config_editing_session.dart';
import '../../domain/models/waveform.dart';
import '../../domain/models/waveform_config_snapshot.dart';
import '../../domain/repositories/controller_repository.dart';

/// Performs the non-UI startup phase of waveform configuration sync.
///
/// It fetches both remote channels first, then compares and persists results.
/// User-facing conflict resolution intentionally belongs to a later phase.
class WaveformConfigSyncCoordinator {
  WaveformConfigSyncCoordinator({
    required ControllerRepository repository,
    required ApiClient apiClient,
    required SessionLifecycle lifecycle,
    required WaveformConfigEditingSession editingSession,
    this.onStateChanged,
    this.onConfigDataChanged,
  }) : _repository = repository,
       _apiClient = apiClient,
       _lifecycle = lifecycle,
       _editingSession = editingSession;

  final ControllerRepository _repository;
  final ApiClient _apiClient;
  final SessionLifecycle _lifecycle;
  final WaveformConfigEditingSession _editingSession;
  final void Function()? onStateChanged;
  final void Function()? onConfigDataChanged;
  Future<void>? _inFlight;
  int? _inFlightGeneration;
  int? _completedGeneration;
  final Map<WaveformChannel, Future<void>> _localUploadInFlight = {};
  Future<void>? _pendingUploadRetryInFlight;

  /// Restores the local controller configuration to bundled defaults, then
  /// fetches the current cloud configuration without holding the database
  /// write queue. Transport failures retain the defaults; malformed or
  /// unapplicable cloud data resets the whole controller configuration back to
  /// defaults so a partial cloud write can never remain visible.
  Future<WaveformConfigFactoryResetResult>
  restoreFactoryDefaultsAndFetchRemote() async {
    final lease = _lifecycle.activeLease;
    if (lease == null) {
      throw StateError(
        'Cannot reset controller configuration without a session',
      );
    }

    await _repository.resetWaveformConfigurationToOfficialDefaults();
    if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;
    onConfigDataChanged?.call();

    final guards = <WaveformChannel, WaveformConfigLocalGuard>{
      for (final channel in WaveformChannel.values)
        channel: await _repository.getLocalChannelConfigGuard(channel),
    };
    if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;

    final responses = await Future.wait(
      WaveformChannel.values
          .map(
            (channel) => _fetch(
              channel,
              channel == WaveformChannel.swing
                  ? ApiEndpoints.querySwing
                  : ApiEndpoints.queryVibration,
            ),
          )
          .toList(growable: false),
    );
    if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;

    var appliedRemoteConfig = false;
    try {
      for (final result in responses) {
        if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;
        // A timeout, offline state, or a missing response preserves the
        // official defaults. Only an actual response that fails validation or
        // application is considered corrupt remote configuration.
        final response = result.response;
        if (response == null) continue;
        final snapshot = await _repository.decodeRemoteChannelConfigSnapshot(
          result.channel,
          response,
        );
        if (snapshot == null) {
          throw StateError('Invalid remote waveform configuration');
        }
        final outcome = await _repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot,
          expectedLocal: guards[result.channel]!,
        );
        if (outcome != WaveformConfigCloudApplyOutcome.applied &&
            outcome != WaveformConfigCloudApplyOutcome.alreadyMatched) {
          throw StateError('Unable to apply remote waveform configuration');
        }
        appliedRemoteConfig = true;
      }
    } catch (error, stackTrace) {
      if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;
      AppLogger().warning(
        '[WaveformConfigSync] remote configuration rejected after factory reset: $error',
      );
      AppLogger().debug('$stackTrace');
      await _repository.resetWaveformConfigurationToOfficialDefaults();
      if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;
      onConfigDataChanged?.call();
      return WaveformConfigFactoryResetResult
          .officialDefaultsAfterRemoteFailure;
    }

    if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;
    if (appliedRemoteConfig) onConfigDataChanged?.call();
    return appliedRemoteConfig
        ? WaveformConfigFactoryResetResult.remoteConfigurationApplied
        : WaveformConfigFactoryResetResult.officialDefaultsRetained;
  }

  Future<void> startForActiveSession() {
    final lease = _lifecycle.activeLease;
    if (lease == null) return Future<void>.value();
    if (_completedGeneration == lease.generation) {
      return Future<void>.value();
    }
    final existing = _inFlight;
    if (existing != null) {
      if (_inFlightGeneration == lease.generation) return existing;
      // Network requests from an old account cannot be cancelled reliably.
      // Let their lease checks discard results, then start the current account
      // immediately afterwards instead of losing its startup check.
      return existing.whenComplete(() {
        if (lease.isCurrent) return startForActiveSession();
      });
    }
    final operation = _run(lease);
    _inFlight = operation;
    _inFlightGeneration = lease.generation;
    return operation.whenComplete(() {
      if (lease.isCurrent) {
        _completedGeneration = lease.generation;
      }
      if (identical(_inFlight, operation)) {
        _inFlight = null;
        _inFlightGeneration = null;
      }
    });
  }

  Future<List<WaveformConfigSnapshot>> pendingForController() async {
    // A user-scoped database can still contain an old session's pending
    // snapshot when a new session is restored. Reconcile it before starting
    // network work as well as afterwards: an already-matching local edit must
    // never be re-offered merely because startup work is still in flight.
    await _reconcilePendingRemoteConfigs();
    await startForActiveSession();
    return _reconcilePendingRemoteConfigs();
  }

  /// Captures the local content/version that the confirmation dialog is
  /// presenting. Callers must pass these guards back to [useLatestCloud] so a
  /// later local edit cannot be overwritten by the cloud-apply transaction.
  Future<Map<WaveformChannel, WaveformConfigLocalGuard>> captureLocalGuards(
    Iterable<WaveformChannel> channels,
  ) async {
    final guards = <WaveformChannel, WaveformConfigLocalGuard>{};
    for (final channel in channels.toSet()) {
      guards[channel] = await _repository.getLocalChannelConfigGuard(channel);
    }
    return guards;
  }

  Future<List<WaveformConfigSnapshot>> _reconcilePendingRemoteConfigs() async {
    if (_lifecycle.activeLease == null || _editingSession.isEditing) {
      return const [];
    }

    final pending = <WaveformConfigSnapshot>[];
    for (final channel in WaveformChannel.values) {
      if (_editingSession.isEditing) return const [];
      final remote = await _repository.getPendingRemoteChannelConfig(channel);
      if (remote == null) continue;
      final local = await _repository.getLocalChannelConfigSnapshot(channel);
      if (_editingSession.isEditing) return const [];
      if (remote.hash == local.hash) {
        await _repository.clearPendingRemoteChannelConfig(channel);
        onStateChanged?.call();
      } else {
        // A snapshot captured during editing has not yet been compared to a
        // stable local revision. It becomes a normal pending conflict only
        // now, after the editing session has ended.
        await _repository.recordRemoteChannelCheck(
          channel: channel,
          remoteSnapshot: remote,
          localHash: local.hash,
        );
        pending.add(remote);
      }
    }
    return pending;
  }

  /// Re-fetches the selected channels and applies the newest cloud snapshot.
  /// The user's explicit cloud choice is authoritative, so the stale dialog
  /// snapshot is never applied after local data may have changed.
  Future<WaveformConfigResolutionResult> useLatestCloud(
    Iterable<WaveformChannel> channels, {
    Map<WaveformChannel, WaveformConfigLocalGuard> expectedLocalGuards =
        const {},
  }) async {
    if (_editingSession.isEditing) {
      throw StateError('Cannot apply remote config while editing');
    }
    final requested = channels.toSet().toList(growable: false);
    final guards = <WaveformChannel, WaveformConfigLocalGuard>{
      for (final channel in requested)
        channel:
            expectedLocalGuards[channel] ??
            await _repository.getLocalChannelConfigGuard(channel),
    };
    final responses = await Future.wait(
      requested
          .map(
            (channel) => _fetch(
              channel,
              channel == WaveformChannel.swing
                  ? ApiEndpoints.querySwing
                  : ApiEndpoints.queryVibration,
            ),
          )
          .toList(growable: false),
    );
    final succeeded = <WaveformChannel>[];
    final applied = <WaveformChannel>[];
    final localChanged = <WaveformChannel>[];
    final failed = <WaveformChannel, Object>{};
    for (final result in responses) {
      final channel = result.channel;
      try {
        if (_editingSession.isEditing) {
          throw StateError('Cannot apply remote config while editing');
        }
        if (result.response == null) throw result.error!;
        final latest = await _repository.decodeRemoteChannelConfigSnapshot(
          channel,
          result.response!,
        );
        if (latest == null) {
          throw StateError('Invalid cloud configuration');
        }
        final outcome = await _repository.applyLatestRemoteChannelConfig(
          snapshot: latest,
          expectedLocal: guards[channel]!,
        );
        switch (outcome) {
          case WaveformConfigCloudApplyOutcome.applied:
            succeeded.add(channel);
            applied.add(channel);
            onStateChanged?.call();
          case WaveformConfigCloudApplyOutcome.alreadyMatched:
            succeeded.add(channel);
            onStateChanged?.call();
          case WaveformConfigCloudApplyOutcome.localChanged:
            localChanged.add(channel);
            onStateChanged?.call();
          case WaveformConfigCloudApplyOutcome.invalid:
            throw StateError('Invalid cloud configuration');
        }
      } catch (error) {
        failed[channel] = error;
        AppLogger().warning(
          '[WaveformConfigSync] ${channel.name} cloud apply rejected: $error',
        );
        await _repository.recordRemoteChannelCheckFailure(channel, error);
      }
    }
    return WaveformConfigResolutionResult(
      succeeded,
      failed,
      applied: applied,
      localChanged: localChanged,
    );
  }

  /// Uploads the current local snapshot, not the snapshot that happened to be
  /// present when the confirmation dialog was opened.
  Future<WaveformConfigResolutionResult> keepLatestLocal(
    Iterable<WaveformChannel> channels,
  ) async {
    if (_editingSession.isEditing) {
      throw StateError('Cannot resolve remote config while editing');
    }
    final succeeded = <WaveformChannel>[];
    final failed = <WaveformChannel, Object>{};
    for (final channel in channels.toSet()) {
      try {
        if (_editingSession.isEditing) {
          throw StateError('Cannot resolve remote config while editing');
        }
        await _repository.enqueueLatestLocalUpload(channel);
        await flushPendingLocalUpload(channel);
        await _repository.clearPendingRemoteChannelConfig(channel);
        succeeded.add(channel);
        onStateChanged?.call();
      } catch (error) {
        failed[channel] = error;
      }
    }
    return WaveformConfigResolutionResult(succeeded, failed);
  }

  /// The editor has committed a newer local configuration. Any remote
  /// snapshot collected before or during that edit is no longer safe to
  /// present; the newest local revision is uploaded by the caller instead.
  Future<void> discardRemotePendingAfterLocalEdit(
    WaveformChannel channel,
  ) async {
    await _repository.clearPendingRemoteChannelConfig(channel);
    onStateChanged?.call();
  }

  /// Announces a committed local waveform/slot edit. The provider layer owns
  /// reloading card data; screens must not invalidate individual providers.
  void notifyLocalConfigDataChanged() => onConfigDataChanged?.call();

  /// Publishes a batch of remote transaction commits after the caller has
  /// finished its processing UI. Resolution methods intentionally do not call
  /// this per channel: cards must not redraw behind an active progress dialog.
  void notifyResolvedConfigDataChanged() => onConfigDataChanged?.call();

  Future<void> _flushLocalUpload(WaveformChannel channel) async {
    final pending = await _repository.getPendingLocalUpload(channel);
    if (pending == null) return;
    final current = await _repository.getLocalChannelConfigSnapshot(channel);
    if (current.hash != pending.snapshot.hash) {
      // A local change happened after this entry was queued. Replace it before
      // sending so a stale request cannot win.
      await _repository.enqueueLatestLocalUpload(channel);
      return _flushLocalUpload(channel);
    }
    final response = await _apiClient.post(
      channel == WaveformChannel.swing
          ? ApiEndpoints.saveSwing
          : ApiEndpoints.saveVibration,
      data: await _repository.buildLocalChannelConfigSavePayload(channel),
    );
    final code = response['code'] as int?;
    if (code != 200 && code != 0) throw StateError('Remote save failed');
    await _repository.completePendingLocalUpload(
      channel,
      revision: pending.revision,
      hash: pending.snapshot.hash,
    );
    // A newer editor save may have replaced the queue while this request was
    // in flight. The guarded completion above leaves that newer revision in
    // place; drain it before releasing the per-channel upload lock.
    if (await _repository.getPendingLocalUpload(channel) != null) {
      await _flushLocalUpload(channel);
    }
  }

  Future<void> flushPendingLocalUploads() async {
    for (final channel in WaveformChannel.values) {
      await flushPendingLocalUpload(channel);
    }
  }

  /// Retries the durable outbox without repeating the startup GET/check flow.
  /// Network availability is only a hint, so every failure remains queued and
  /// is intentionally swallowed after logging.
  Future<void> retryPendingLocalUploads() {
    final lease = _lifecycle.activeLease;
    if (lease == null) return Future<void>.value();
    final existing = _pendingUploadRetryInFlight;
    if (existing != null) return existing;

    late final Future<void> operation;
    operation = _retryPendingLocalUploads(lease).whenComplete(() {
      if (identical(_pendingUploadRetryInFlight, operation)) {
        _pendingUploadRetryInFlight = null;
      }
    });
    _pendingUploadRetryInFlight = operation;
    return operation;
  }

  Future<void> _retryPendingLocalUploads(SessionLease lease) async {
    for (final channel in WaveformChannel.values) {
      if (!lease.isCurrent) return;
      try {
        await flushPendingLocalUpload(channel);
      } catch (error, stackTrace) {
        if (lease.isCurrent) {
          AppLogger().warning(
            '[WaveformConfigSync] ${channel.name} outbox retry failed: $error',
          );
          AppLogger().debug('$stackTrace');
        }
      }
    }
  }

  /// Attempts the newest queued local revision for one channel. A failed
  /// request deliberately leaves its outbox entry intact for a later session.
  Future<void> flushPendingLocalUpload(WaveformChannel channel) async {
    final existing = _localUploadInFlight[channel];
    if (existing != null) return existing;

    late final Future<void> operation;
    operation = _flushLocalUpload(channel).whenComplete(() {
      if (identical(_localUploadInFlight[channel], operation)) {
        _localUploadInFlight.remove(channel);
      }
      onStateChanged?.call();
    });
    _localUploadInFlight[channel] = operation;
    return operation;
  }

  Future<void> _run(SessionLease lease) async {
    // The database belongs to a user, not to an authentication session. A
    // forced logout followed by a login on the same device would otherwise
    // inherit the previous session's TTL and pending cloud snapshot. Those
    // results may be stale after the account was active on another device.
    for (final channel in WaveformChannel.values) {
      await _repository.clearRemoteChannelCheckCache(channel);
      if (!lease.isCurrent) return;
    }
    await _repository.initializeOfficialCatalog();
    if (!lease.isCurrent) return;
    try {
      await retryPendingLocalUploads();
    } catch (error, stackTrace) {
      AppLogger().warning('[WaveformConfigSync] pending upload failed: $error');
      AppLogger().debug('$stackTrace');
    }
    if (!lease.isCurrent) return;
    // The launcher invokes this once per SessionLease generation. Do not use
    // a user-database TTL here: that TTL can outlive a server-forced logout
    // and suppress the first check of a newly authenticated session.
    const channels = WaveformChannel.values;
    final responses = await Future.wait(
      channels
          .map(
            (channel) => _fetch(
              channel,
              channel == WaveformChannel.swing
                  ? ApiEndpoints.querySwing
                  : ApiEndpoints.queryVibration,
            ),
          )
          .toList(growable: false),
    );
    if (!lease.isCurrent) return;

    for (final result in responses) {
      if (!lease.isCurrent) return;
      final channel = result.channel;
      try {
        final response = result.response;
        if (response == null) throw result.error!;
        final remote = await _repository.decodeRemoteChannelConfigSnapshot(
          channel,
          response,
        );
        if (!lease.isCurrent) return;
        if (remote == null) {
          throw StateError('Remote waveform configuration is invalid');
        }
        final local = await _repository.getLocalChannelConfigSnapshot(channel);
        if (!lease.isCurrent) return;
        if (_editingSession.isEditing) {
          if (_editingSession.hasLocalPriority(channel)) {
            // A successful save during this editor lifetime wins over any
            // response that was started before it. Do not recreate pending.
            continue;
          }
          await _repository.recordDeferredRemoteChannelCheck(
            channel: channel,
            remoteSnapshot: remote,
          );
          onStateChanged?.call();
          continue;
        }
        await _repository.recordRemoteChannelCheck(
          channel: channel,
          remoteSnapshot: remote,
          localHash: local.hash,
        );
        onStateChanged?.call();
      } catch (error, stackTrace) {
        if (!lease.isCurrent) return;
        AppLogger().warning(
          '[WaveformConfigSync] ${channel.name} startup check failed: $error',
        );
        AppLogger().debug('$stackTrace');
        await _repository.recordRemoteChannelCheckFailure(channel, error);
        onStateChanged?.call();
      }
    }
  }

  Future<_ChannelResponse> _fetch(
    WaveformChannel channel,
    String endpoint,
  ) async {
    try {
      return _ChannelResponse(
        channel,
        response: await _apiClient.get(endpoint),
      );
    } catch (error) {
      return _ChannelResponse(channel, error: error);
    }
  }
}

enum WaveformConfigFactoryResetResult {
  remoteConfigurationApplied,
  officialDefaultsRetained,
  officialDefaultsAfterRemoteFailure,
  cancelled,
}

/// Bridges the independent session and storage lifecycles without coupling
/// authentication to controller/database providers.
class WaveformConfigSyncLauncher {
  WaveformConfigSyncLauncher({
    required SessionLifecycle lifecycle,
    required bool Function(String userId) isStorageReadyFor,
    required Future<void> Function() startCoordinator,
    Future<void> Function()? retryPendingUploads,
    Stream<void>? networkAvailable,
  }) : _lifecycle = lifecycle,
       _isStorageReadyFor = isStorageReadyFor,
       _startCoordinator = startCoordinator,
       _retryPendingUploads = retryPendingUploads {
    _lifecycleSubscription = _lifecycle.changes.listen((_) => startIfReady());
    _networkSubscription = networkAvailable?.listen((_) => retryIfReady());
  }

  final SessionLifecycle _lifecycle;
  final bool Function(String userId) _isStorageReadyFor;
  final Future<void> Function() _startCoordinator;
  final Future<void> Function()? _retryPendingUploads;
  late final StreamSubscription<SessionSnapshot> _lifecycleSubscription;
  StreamSubscription<void>? _networkSubscription;
  int? _startedGeneration;
  bool _disposed = false;

  void startIfReady() {
    if (_disposed) return;
    final lease = _lifecycle.activeLease;
    if (lease == null) {
      _startedGeneration = null;
      return;
    }
    if (!_isStorageReadyFor(lease.userId) ||
        _startedGeneration == lease.generation) {
      return;
    }
    _startedGeneration = lease.generation;
    unawaited(_start(lease));
  }

  Future<void> _start(SessionLease lease) async {
    try {
      await _startCoordinator();
    } catch (error, stackTrace) {
      // Startup sync is best effort and must never affect authentication.
      if (lease.isCurrent) {
        AppLogger().warning('[WaveformConfigSync] startup failed: $error');
        AppLogger().debug('$stackTrace');
      }
    }
  }

  void retryIfReady() {
    if (_disposed) return;
    final lease = _lifecycle.activeLease;
    if (lease == null || !_isStorageReadyFor(lease.userId)) return;
    final retry = _retryPendingUploads;
    if (retry == null) return;
    unawaited(_retry(lease, retry));
  }

  Future<void> _retry(SessionLease lease, Future<void> Function() retry) async {
    try {
      await retry();
    } catch (error, stackTrace) {
      if (lease.isCurrent) {
        AppLogger().warning('[WaveformConfigSync] outbox retry failed: $error');
        AppLogger().debug('$stackTrace');
      }
    }
  }

  void dispose() {
    _disposed = true;
    _lifecycleSubscription.cancel();
    _networkSubscription?.cancel();
  }
}

class _ChannelResponse {
  const _ChannelResponse(this.channel, {this.response, this.error});

  final WaveformChannel channel;
  final Map<String, dynamic>? response;
  final Object? error;
}

class WaveformConfigResolutionResult {
  const WaveformConfigResolutionResult(
    this.succeeded,
    this.failed, {
    this.applied = const [],
    this.localChanged = const [],
  });

  final List<WaveformChannel> succeeded;
  final Map<WaveformChannel, Object> failed;
  final List<WaveformChannel> applied;
  final List<WaveformChannel> localChanged;

  bool get isCompleteSuccess => failed.isEmpty && localChanged.isEmpty;
}
