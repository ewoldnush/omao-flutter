import 'dart:async';
import '../../../../core/devices/models/configuration_scope.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../data/remote_waveform_config_normalizer.dart';
import '../../domain/models/favorite_slot.dart';
import '../../domain/services/favorite_slot_validator.dart';
import '../../domain/services/waveform_collection_validator.dart';
import '../../domain/services/waveform_content_validator.dart';
import '../../domain/services/waveform_config_snapshot_comparator.dart';
import 'remote_waveform_config_fetcher.dart';
import 'waveform_config_editing_session.dart';
import '../../domain/models/waveform.dart';
import '../../domain/models/waveform_config_snapshot.dart';
import '../../domain/repositories/controller_repository.dart';

/// Performs remote controller-config synchronization after catalog initialization.
///
/// The caller is responsible for starting this only after a successful catalog
/// initialization for the active storage/session. This coordinator never
/// repairs or initializes the catalog itself.
class WaveformConfigSyncCoordinator {
  WaveformConfigSyncCoordinator({
    required ControllerRepository repository,
    required ApiClient apiClient,
    required SessionLifecycle lifecycle,
    required WaveformConfigEditingSession editingSession,
    RemoteWaveformConfigFetcher? fetcher,
    WaveformConfigSnapshotComparator comparator =
        const WaveformConfigSnapshotComparator(),
    this.onStateChanged,
    this.onConfigDataChanged,
    ConfigurationScope configurationScope = ConfigurationScope.omaoOne,
  }) : _repository = repository,
       _apiClient = apiClient,
       _lifecycle = lifecycle,
       _editingSession = editingSession,
       _fetcher = fetcher ?? RemoteWaveformConfigFetcher(apiClient: apiClient),
       _comparator = comparator,
       _configurationScope = configurationScope {
    if (_repository.configurationScope != configurationScope) {
      throw ArgumentError(
        'Repository scope does not match the sync coordinator scope',
      );
    }
  }

  final ControllerRepository _repository;
  final ApiClient _apiClient;
  final SessionLifecycle _lifecycle;
  final WaveformConfigEditingSession _editingSession;
  final RemoteWaveformConfigFetcher _fetcher;
  final WaveformConfigSnapshotComparator _comparator;
  final ConfigurationScope _configurationScope;
  final void Function()? onStateChanged;
  final void Function()? onConfigDataChanged;
  Future<void>? _inFlight;
  int? _inFlightGeneration;
  int? _completedGeneration;
  final Map<WaveformChannel, Future<void>> _localUploadInFlight = {};
  Future<void>? _pendingUploadRetryInFlight;

  Iterable<WaveformChannel> get _supportedChannels =>
      _configurationScope == ConfigurationScope.omaoMio
          ? const [WaveformChannel.vibration]
          : WaveformChannel.values;

  /// Every request now carries an explicit product scope. Responses without a
  /// scope are interpreted by the fetcher as legacy OMAO One data and are
  /// therefore rejected for MIO before any local state can be changed.
  bool get _hasScopedRemoteProtocol => true;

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
    if (!_hasScopedRemoteProtocol) {
      return WaveformConfigFactoryResetResult.officialDefaultsRetained;
    }

    final guards = <WaveformChannel, WaveformConfigLocalGuard>{
      for (final channel in _supportedChannels)
        channel: await _repository.getLocalChannelConfigGuard(channel),
    };
    if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;

    final responses = await Future.wait(
      _supportedChannels.map(_fetch).toList(growable: false),
    );
    if (!lease.isCurrent) return WaveformConfigFactoryResetResult.cancelled;

    var appliedRemoteConfig = false;
    // Applying a channel is its own database transaction. If the session
    // changes between channels (or while a transaction is finishing), a
    // previous channel may already have committed. Factory reset promises an
    // all-or-default result, so that old repository must be restored before
    // returning cancellation. Do not publish a state change: its UI/session
    // no longer owns this operation.
    var remoteApplicationMayHaveMutated = false;
    Future<WaveformConfigFactoryResetResult>
    cancelWithOfficialDefaults() async {
      if (!remoteApplicationMayHaveMutated) {
        return WaveformConfigFactoryResetResult.cancelled;
      }
      try {
        await _repository.resetWaveformConfigurationToOfficialDefaults();
      } catch (error, stackTrace) {
        // The old user storage can legitimately be closed while an account
        // switch is in progress. Never redirect this cleanup to the new
        // session, and never turn cancellation into UI-visible failure.
        AppLogger().warning(
          '[WaveformConfigSync] unable to restore old factory-reset storage after session change: $error',
        );
        AppLogger().debug('$stackTrace');
      }
      return WaveformConfigFactoryResetResult.cancelled;
    }

    try {
      for (final result in responses) {
        if (!lease.isCurrent) return cancelWithOfficialDefaults();
        // A timeout, offline state, or a missing response preserves the
        // official defaults. Only an actual response that fails validation or
        // application is considered corrupt remote configuration.
        final payload = result.payload;
        // Offline/transport failures retain the freshly restored defaults,
        // while a server response that cannot be decoded is a rejected cloud
        // configuration and must restore the whole factory-reset result.
        if (payload == null) {
          if (result.isInvalidRemotePayload) throw result.error!;
          continue;
        }
        final snapshot = await _normalizeRemotePayload(payload);
        if (!lease.isCurrent) {
          return cancelWithOfficialDefaults();
        }
        if (snapshot == null) {
          throw StateError('Invalid remote waveform configuration');
        }
        remoteApplicationMayHaveMutated = true;
        final outcome = await _repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot,
          expectedLocal: guards[result.channel]!,
        );
        if (!lease.isCurrent) {
          return cancelWithOfficialDefaults();
        }
        if (outcome != WaveformConfigCloudApplyOutcome.applied &&
            outcome != WaveformConfigCloudApplyOutcome.alreadyMatched) {
          throw StateError('Unable to apply remote waveform configuration');
        }
        appliedRemoteConfig = true;
      }
    } catch (error, stackTrace) {
      if (!lease.isCurrent) return cancelWithOfficialDefaults();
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

    if (!lease.isCurrent) return cancelWithOfficialDefaults();
    if (appliedRemoteConfig) onConfigDataChanged?.call();
    return appliedRemoteConfig
        ? WaveformConfigFactoryResetResult.remoteConfigurationApplied
        : WaveformConfigFactoryResetResult.officialDefaultsRetained;
  }

  Future<void> startForActiveSession() {
    if (!_hasScopedRemoteProtocol) return Future<void>.value();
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
    for (final channel in _supportedChannels) {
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
    final lease = _lifecycle.activeLease;
    if (lease == null) return const WaveformConfigResolutionResult.cancelled();
    if (_editingSession.isEditing) {
      throw StateError('Cannot apply remote config while editing');
    }
    final requested = channels.toSet().toList(growable: false);
    final guards = <WaveformChannel, WaveformConfigLocalGuard>{};
    for (final channel in requested) {
      if (!lease.isCurrent) {
        return const WaveformConfigResolutionResult.cancelled();
      }
      guards[channel] =
          expectedLocalGuards[channel] ??
          await _repository.getLocalChannelConfigGuard(channel);
      if (!lease.isCurrent) {
        return const WaveformConfigResolutionResult.cancelled();
      }
    }
    final responses = await Future.wait(
      requested.map(_fetch).toList(growable: false),
    );
    if (!lease.isCurrent) {
      return const WaveformConfigResolutionResult.cancelled();
    }
    final succeeded = <WaveformChannel>[];
    final applied = <WaveformChannel>[];
    final localChanged = <WaveformChannel>[];
    final failed = <WaveformChannel, Object>{};
    for (final result in responses) {
      if (!lease.isCurrent) {
        return const WaveformConfigResolutionResult.cancelled();
      }
      final channel = result.channel;
      try {
        if (_editingSession.isEditing) {
          throw StateError('Cannot apply remote config while editing');
        }
        if (result.payload == null) throw result.error!;
        final latest = await _normalizeRemotePayload(result.payload!);
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
        if (latest == null) {
          throw StateError('Invalid cloud configuration');
        }
        final outcome = await _repository.applyLatestRemoteChannelConfig(
          snapshot: latest,
          expectedLocal: guards[channel]!,
        );
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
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
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
        failed[channel] = error;
        AppLogger().warning(
          '[WaveformConfigSync] ${channel.name} cloud apply rejected: $error',
        );
        await _repository.recordRemoteChannelCheckFailure(channel, error);
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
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
    final lease = _lifecycle.activeLease;
    if (lease == null) return const WaveformConfigResolutionResult.cancelled();
    if (_editingSession.isEditing) {
      throw StateError('Cannot resolve remote config while editing');
    }
    final succeeded = <WaveformChannel>[];
    final failed = <WaveformChannel, Object>{};
    for (final channel in channels.toSet()) {
      try {
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
        if (_editingSession.isEditing) {
          throw StateError('Cannot resolve remote config while editing');
        }
        await _repository.enqueueLatestLocalUpload(channel);
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
        await _flushPendingLocalUpload(channel, lease);
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
        await _repository.clearPendingRemoteChannelConfig(channel);
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
        succeeded.add(channel);
        onStateChanged?.call();
      } catch (error) {
        if (!lease.isCurrent) {
          return const WaveformConfigResolutionResult.cancelled();
        }
        failed[channel] = error;
      }
    }
    return WaveformConfigResolutionResult(succeeded, failed);
  }

  /// The editor has committed a newer local configuration. Any remote
  /// snapshot collected before or during that edit is no longer safe to
  /// present; the newest local revision is uploaded by the caller instead.
  Future<void> discardRemotePendingAfterLocalEdit(
    WaveformChannel channel, {
    required SessionLease? editLease,
  }) async {
    if (editLease == null || !editLease.isCurrent) return;
    try {
      await _repository.clearPendingRemoteChannelConfig(channel);
    } catch (_) {
      // A user-storage transition can reject a write that was queued after
      // the edit started but before this short transaction began. The old
      // editor must then finish silently rather than report an error in the
      // new account's UI.
      if (!editLease.isCurrent) return;
      rethrow;
    }
    if (!editLease.isCurrent) return;
    onStateChanged?.call();
  }

  /// Announces a committed local waveform/slot edit. The provider layer owns
  /// reloading card data; screens must not invalidate individual providers.
  void notifyLocalConfigDataChanged({required SessionLease? editLease}) {
    if (editLease == null || !editLease.isCurrent) return;
    onConfigDataChanged?.call();
  }

  /// Publishes a batch of remote transaction commits after the caller has
  /// finished its processing UI. Resolution methods intentionally do not call
  /// this per channel: cards must not redraw behind an active progress dialog.
  void notifyResolvedConfigDataChanged() => onConfigDataChanged?.call();

  Future<void> _flushLocalUpload(
    WaveformChannel channel,
    SessionLease lease,
  ) async {
    if (!lease.isCurrent) return;
    final pending = await _repository.getPendingLocalUpload(channel);
    if (!lease.isCurrent) return;
    if (pending == null) return;
    final current = await _repository.getLocalChannelConfigSnapshot(channel);
    if (!lease.isCurrent) return;
    if (current.hash != pending.snapshot.hash) {
      // A local change happened after this entry was queued. Replace it before
      // sending so a stale request cannot win.
      await _repository.enqueueLatestLocalUpload(channel);
      if (!lease.isCurrent) return;
      return _flushLocalUpload(channel, lease);
    }
    final payload = await _repository.buildLocalChannelConfigSavePayload(
      channel,
    );
    if (!lease.isCurrent) return;
    final scopedPayload = <String, dynamic>{
      ...payload,
      'scope': _configurationScope.storageCode,
    };
    final response = await _apiClient.post(
      channel == WaveformChannel.swing
          ? ApiEndpoints.saveSwing
          : ApiEndpoints.saveVibration,
      data: scopedPayload,
    );
    if (!lease.isCurrent) return;
    final code = response['code'] as int?;
    if (code != 200 && code != 0) throw StateError('Remote save failed');
    await _repository.completePendingLocalUpload(
      channel,
      revision: pending.revision,
      hash: pending.snapshot.hash,
    );
    if (!lease.isCurrent) return;
    // A newer editor save may have replaced the queue while this request was
    // in flight. The guarded completion above leaves that newer revision in
    // place; drain it before releasing the per-channel upload lock.
    if (await _repository.getPendingLocalUpload(channel) != null) {
      if (!lease.isCurrent) return;
      await _flushLocalUpload(channel, lease);
    }
  }

  Future<void> flushPendingLocalUploads() async {
    if (!_hasScopedRemoteProtocol) return;
    final lease = _lifecycle.activeLease;
    if (lease == null) return;
    for (final channel in _supportedChannels) {
      if (!lease.isCurrent) return;
      await _flushPendingLocalUpload(channel, lease);
    }
  }

  /// Retries the durable outbox without repeating the startup GET/check flow.
  /// Network availability is only a hint, so every failure remains queued and
  /// is intentionally swallowed after logging.
  Future<void> retryPendingLocalUploads() {
    if (!_hasScopedRemoteProtocol) return Future<void>.value();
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
    for (final channel in _supportedChannels) {
      if (!lease.isCurrent) return;
      try {
        await _flushPendingLocalUpload(channel, lease);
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
    if (!_hasScopedRemoteProtocol) return;
    final lease = _lifecycle.activeLease;
    if (lease == null) return;
    await _flushPendingLocalUpload(channel, lease);
  }

  Future<void> _flushPendingLocalUpload(
    WaveformChannel channel,
    SessionLease lease,
  ) async {
    if (!lease.isCurrent) return;
    final existing = _localUploadInFlight[channel];
    if (existing != null) return existing;

    late final Future<void> operation;
    operation = _flushLocalUpload(channel, lease).whenComplete(() {
      if (identical(_localUploadInFlight[channel], operation)) {
        _localUploadInFlight.remove(channel);
      }
      if (lease.isCurrent) onStateChanged?.call();
    });
    _localUploadInFlight[channel] = operation;
    return operation;
  }

  Future<void> _run(SessionLease lease) async {
    // The database belongs to a user, not to an authentication session. A
    // forced logout followed by a login on the same device would otherwise
    // inherit the previous session's TTL and pending cloud snapshot. Those
    // results may be stale after the account was active on another device.
    for (final channel in _supportedChannels) {
      await _repository.clearRemoteChannelCheckCache(channel);
      if (!lease.isCurrent) return;
    }
    try {
      await _retryPendingLocalUploads(lease);
    } catch (error, stackTrace) {
      AppLogger().warning('[WaveformConfigSync] pending upload failed: $error');
      AppLogger().debug('$stackTrace');
    }
    if (!lease.isCurrent) return;
    // The launcher invokes this once per SessionLease generation. Do not use
    // a user-database TTL here: that TTL can outlive a server-forced logout
    // and suppress the first check of a newly authenticated session.
    final channels = _supportedChannels;
    final responses = await Future.wait(
      channels.map(_fetch).toList(growable: false),
    );
    if (!lease.isCurrent) return;

    for (final result in responses) {
      if (!lease.isCurrent) return;
      final channel = result.channel;
      try {
        final payload = result.payload;
        if (payload == null) throw result.error!;
        final remote = await _normalizeRemotePayload(payload);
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
          if (!lease.isCurrent) return;
          onStateChanged?.call();
          continue;
        }
        final comparison = _comparator.compare(
          WaveformConfigSnapshotComparisonRequest(local: local, remote: remote),
        );
        await _repository.recordRemoteChannelCheck(
          channel: channel,
          remoteSnapshot: remote,
          localHash: switch (comparison) {
            EquivalentWaveformConfigSnapshot(:final canonicalHash) =>
              canonicalHash,
            DifferentWaveformConfigSnapshot(:final localHash) => localHash,
          },
        );
        if (!lease.isCurrent) return;
        onStateChanged?.call();
      } catch (error, stackTrace) {
        if (!lease.isCurrent) return;
        AppLogger().warning(
          '[WaveformConfigSync] ${channel.name} startup check failed: $error',
        );
        AppLogger().debug('$stackTrace');
        await _repository.recordRemoteChannelCheckFailure(channel, error);
        if (!lease.isCurrent) return;
        onStateChanged?.call();
      }
    }
  }

  Future<_ChannelResponse> _fetch(WaveformChannel channel) async {
    final outcome = await _fetcher.fetch(
      RemoteWaveformConfigFetchRequest(
        channels: [channel],
        configurationScope: _configurationScope,
      ),
    );
    return switch (outcome[channel]) {
      RemoteWaveformConfigFetchSuccess(:final payload) => _ChannelResponse(
        channel,
        payload: payload,
      ),
      RemoteWaveformConfigFetchFailure(:final diagnostics, :final kind) =>
        _ChannelResponse(
          channel,
          error: StateError(diagnostics.join('; ')),
          isInvalidRemotePayload:
              kind == RemoteWaveformConfigFetchFailureKind.invalidPayload ||
              kind == RemoteWaveformConfigFetchFailureKind.malformedResponse,
        ),
    };
  }

  Future<WaveformConfigSnapshot?> _normalizeRemotePayload(
    RemoteWaveformConfigPayload payload,
  ) async {
    final waveforms = await _repository.getWaveformsByChannel(payload.channel);
    final normalized = const RemoteWaveformConfigNormalizer().normalize(
      RemoteWaveformConfigNormalizationRequest(
        channel: payload.channel,
        slots: payload.slots,
        officialKeysByWaveformKey: {
          for (final waveform in waveforms)
            if (waveform.effectiveKind == WaveformKind.official &&
                waveform.officialKey != null)
              waveform.waveformKey: waveform.officialKey!,
        },
        officialKeysByName: {
          for (final waveform in waveforms)
            if (waveform.effectiveKind == WaveformKind.official &&
                waveform.officialKey != null)
              waveform.name.trim(): waveform.officialKey!,
        },
      ),
    );
    return switch (normalized) {
      ValidRemoteWaveformConfigNormalization(:final snapshot)
          when _isValidRemoteConfiguration(payload, snapshot, waveforms) =>
        snapshot,
      InvalidRemoteWaveformConfigNormalization() => null,
      _ => null,
    };
  }

  /// Applies the same intrinsic, collection, and slot invariants used by the
  /// controller domain before a remote snapshot is comparable or persistable.
  /// Remote custom entries do not yet have database IDs, so this validation
  /// uses deterministic ephemeral IDs only within this candidate snapshot.
  bool _isValidRemoteConfiguration(
    RemoteWaveformConfigPayload payload,
    WaveformConfigSnapshot snapshot,
    List<Waveform> localWaveforms,
  ) {
    const contentValidator = WaveformContentValidator();
    const collectionValidator = WaveformCollectionValidator();
    const slotValidator = FavoriteSlotValidator();
    final localOfficialByKey = {
      for (final waveform in localWaveforms)
        if (waveform.effectiveKind == WaveformKind.official &&
            waveform.officialKey != null)
          waveform.officialKey!: waveform,
    };
    final accepted = <ValidatedWaveformCandidate>[];

    // Official candidates come from the already-validated initialized catalog.
    // Do not re-audit their persisted content here: the Authority/init flow is
    // the single owner of that validation boundary.
    for (final waveform in localOfficialByKey.values) {
      accepted.add(
        ValidatedWaveformCandidate(
          waveform: waveform,
          contentValidation: WaveformContentValidationResult(
            issues: const [],
            normalizedName: waveform.name.trim(),
          ),
        ),
      );
    }

    final customIdByIdentity = <String, int>{};
    var nextEphemeralId = -1;
    for (final slot in payload.slots) {
      if (slot.isEmpty || slot.kind == WaveformKind.official) continue;
      final waveform = slot.waveform;
      final identity =
          waveform.waveformKey.trim().isNotEmpty
              ? 'key:${waveform.waveformKey.trim()}'
              : 'legacy:${waveform.name.trim()}';
      if (customIdByIdentity.containsKey(identity)) continue;
      final content = contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: waveform,
          // Configuration transport represents the first frame at the first
          // slider interval rather than t=0. Authority-candidate mode keeps
          // the shared content rules while accepting that wire convention.
          context: WaveformContentValidationContext.authorityCandidate,
          expectedKind: WaveformKind.custom,
        ),
      );
      if (!content.isValid) return false;
      final candidate = ValidatedWaveformCandidate(
        waveform: waveform.copyWith(id: nextEphemeralId),
        contentValidation: content,
      );
      final collection = collectionValidator.validate(
        WaveformCollectionValidationRequest(
          candidate: candidate,
          channelWaveforms: accepted,
          operation: WaveformCollectionValidationOperation.create,
        ),
      );
      if (!collection.isValid) return false;
      customIdByIdentity[identity] = nextEphemeralId--;
      accepted.add(candidate);
    }

    final slotCandidates = <FavoriteSlot>[];
    for (final slot in snapshot.slots) {
      final waveformId = switch (slot) {
        WaveformConfigSlotSnapshot(:final officialKey?) =>
          localOfficialByKey[officialKey]?.id,
        WaveformConfigSlotSnapshot(:final name?) =>
          customIdByIdentity[slot.waveformKey?.trim().isNotEmpty == true
              ? 'key:${slot.waveformKey!.trim()}'
              : 'legacy:${name.trim()}'],
        _ => null,
      };
      if (waveformId == null) continue;
      slotCandidates.add(
        FavoriteSlot(
          channel: snapshot.channel,
          page: slot.page,
          index: slot.index,
          waveformId: waveformId,
        ),
      );
    }
    final slotResult = slotValidator.validate(
      FavoriteSlotValidationRequest(
        candidateSlots: slotCandidates,
        eligibleWaveforms: accepted
            .map(
              (candidate) => FavoriteSlotEligibleWaveform(
                id: candidate.waveform.id,
                waveformKey: candidate.waveform.waveformKey,
                channel: candidate.waveform.channel,
              ),
            )
            .toList(growable: false),
        pageCount: 3,
        slotsPerPage: 4,
      ),
    );
    return slotResult.invalidCandidates.isEmpty;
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
  const _ChannelResponse(
    this.channel, {
    this.payload,
    this.error,
    this.isInvalidRemotePayload = false,
  });

  final WaveformChannel channel;
  final RemoteWaveformConfigPayload? payload;
  final Object? error;
  final bool isInvalidRemotePayload;
}

class WaveformConfigResolutionResult {
  const WaveformConfigResolutionResult(
    this.succeeded,
    this.failed, {
    this.applied = const [],
    this.localChanged = const [],
    this.cancelled = false,
  });

  const WaveformConfigResolutionResult.cancelled()
    : this(const [], const {}, cancelled: true);

  final List<WaveformChannel> succeeded;
  final Map<WaveformChannel, Object> failed;
  final List<WaveformChannel> applied;
  final List<WaveformChannel> localChanged;
  final bool cancelled;

  bool get isCompleteSuccess =>
      !cancelled && failed.isEmpty && localChanged.isEmpty;
}
