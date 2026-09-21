import 'dart:async';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_lifecycle.dart';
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
    this.onStateChanged,
  }) : _repository = repository,
       _apiClient = apiClient,
       _lifecycle = lifecycle;

  final ControllerRepository _repository;
  final ApiClient _apiClient;
  final SessionLifecycle _lifecycle;
  final void Function()? onStateChanged;
  Future<void>? _inFlight;
  int? _inFlightGeneration;
  int? _completedGeneration;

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
    // snapshot when a new session is restored. Wait for this generation's
    // reset-and-compare pass so the UI never presents that stale snapshot.
    await startForActiveSession();
    if (_lifecycle.activeLease == null) return const [];

    final pending = <WaveformConfigSnapshot>[];
    for (final channel in WaveformChannel.values) {
      final remote = await _repository.getPendingRemoteChannelConfig(channel);
      if (remote == null) continue;
      final local = await _repository.getLocalChannelConfigSnapshot(channel);
      if (remote.hash == local.hash) {
        await _repository.clearPendingRemoteChannelConfig(channel);
        onStateChanged?.call();
      } else {
        pending.add(remote);
      }
    }
    return pending;
  }

  Future<void> useCloud(List<WaveformConfigSnapshot> snapshots) async {
    for (final snapshot in snapshots) {
      final local = await _repository.getLocalChannelConfigSnapshot(
        snapshot.channel,
      );
      if (local.hash == snapshot.hash) continue;
      if (!await _repository.applyPendingRemoteChannelConfig(snapshot)) {
        throw StateError(
          'Failed to apply remote ${snapshot.channel.name} config',
        );
      }
      onStateChanged?.call();
    }
  }

  Future<void> keepLocal(List<WaveformConfigSnapshot> snapshots) async {
    for (final remote in snapshots) {
      await _repository.enqueueLatestLocalUpload(remote.channel);
      await _flushLocalUpload(remote.channel);
      await _repository.clearPendingRemoteChannelConfig(remote.channel);
      onStateChanged?.call();
    }
  }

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
  }

  Future<void> flushPendingLocalUploads() async {
    for (final channel in WaveformChannel.values) {
      await _flushLocalUpload(channel);
    }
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
      await flushPendingLocalUploads();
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

/// Bridges the independent session and storage lifecycles without coupling
/// authentication to controller/database providers.
class WaveformConfigSyncLauncher {
  WaveformConfigSyncLauncher({
    required SessionLifecycle lifecycle,
    required bool Function(String userId) isStorageReadyFor,
    required Future<void> Function() startCoordinator,
  }) : _lifecycle = lifecycle,
       _isStorageReadyFor = isStorageReadyFor,
       _startCoordinator = startCoordinator {
    _lifecycleSubscription = _lifecycle.changes.listen((_) => startIfReady());
  }

  final SessionLifecycle _lifecycle;
  final bool Function(String userId) _isStorageReadyFor;
  final Future<void> Function() _startCoordinator;
  late final StreamSubscription<SessionSnapshot> _lifecycleSubscription;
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

  void dispose() {
    _disposed = true;
    _lifecycleSubscription.cancel();
  }
}

class _ChannelResponse {
  const _ChannelResponse(this.channel, {this.response, this.error});

  final WaveformChannel channel;
  final Map<String, dynamic>? response;
  final Object? error;
}
