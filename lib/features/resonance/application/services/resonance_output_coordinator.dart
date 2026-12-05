import 'dart:async';

import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_control_target.dart';
import '../../../device/application/control/device_output_contract.dart';
import '../providers/signal_providers.dart';
import 'signal_sync_service.dart';

/// One exact Device session that Resonance may fan output out to.
class ResonanceOutputTarget {
  const ResonanceOutputTarget({required this.product, required this.target});

  factory ResonanceOutputTarget.fromRuntime(DeviceRuntimeSnapshot runtime) =>
      ResonanceOutputTarget(
        product: runtime.product!,
        target: DeviceSignalControlTarget(
          logicalDeviceId: runtime.logicalDeviceId,
          connectionSessionId: runtime.connectionSessionId,
        ),
      );

  final OmaoProductId product;
  final DeviceSignalControlTarget target;
}

/// Owns Resonance's grants across all ready Device runtimes.
///
/// Device remains the authority for each exact session. This coordinator only
/// performs feature-level fan-out, and serializes reconciliation so a late
/// acquire can never outlive a mode switch or runtime removal.
class ResonanceOutputCoordinator implements ResonancePlaybackOutput {
  static const _tag = 'ResonanceOutputCoordinator';

  ResonanceOutputCoordinator({
    required DeviceControlActions actions,
    required ResonanceSignalOutputRouter router,
    Duration idleTimeout = const Duration(seconds: 5),
  }) : _actions = actions,
       _router = router,
       _idleTimeout = idleTimeout {
    _router.addRejectedGrantListener(_handleRejectedGrant);
  }

  final DeviceControlActions _actions;
  final ResonanceSignalOutputRouter _router;
  final Duration _idleTimeout;
  final Map<String, ResonanceRoutedOutputGrant> _grants = {};
  final Map<String, DeviceOutputRequest> _requests = {};
  final Map<String, StreamSubscription<DeviceOutputControlState>>
  _stateSubscriptions = {};
  final Set<String> _rejectedTargetKeys = <String>{};
  final StreamController<ResonanceSyncState> _states =
      StreamController<ResonanceSyncState>.broadcast();
  final Map<OmaoProductId, DeviceOutputControlState> _targetStates = {};
  final Map<String, DeviceOutputRejectionReason> _rejections = {};
  final Map<String, _TargetOutputFence> _fences = {};

  _ResonanceOutputRequest _desired = const _ResonanceOutputRequest.off();
  Future<void> _tail = Future<void>.value();
  var _disposed = false;

  /// The feature projection of Device facts. A product is authorized only
  /// while its exact Device state names Resonance's live grant.
  Stream<ResonanceSyncState> get states => _states.stream;

  ResonanceSyncState get state {
    final grantIds = <OmaoProductId, DeviceOutputGrantId>{
      for (final routed in _grants.values) routed.product: routed.grant.id,
    };
    final targets = <OmaoProductId, ResonanceTargetSyncState>{};
    for (final target in _desired.targets.values) {
      final key = target.target.key;
      final deviceState = _targetStates[target.product];
      final grantId = grantIds[target.product];
      final rejection = _rejections[key];
      final routed = _grants[key];
      final isGranted =
          routed != null && deviceState?.isActive(routed.grant) == true;
      targets[target.product] = ResonanceTargetSyncState(
        target: target.target,
        status:
            isGranted
                ? ResonanceTargetSyncStatus.granted
                : _requests.containsKey(key)
                ? ResonanceTargetSyncStatus.requesting
                : rejection != null
                ? rejection == DeviceOutputRejectionReason.targetUnavailable
                    ? ResonanceTargetSyncStatus.unavailable
                    : ResonanceTargetSyncStatus.rejected
                : deviceState?.status == DeviceOutputControlStatus.unavailable
                ? ResonanceTargetSyncStatus.unavailable
                : deviceState?.status == DeviceOutputControlStatus.revoked ||
                    deviceState?.status ==
                        DeviceOutputControlStatus.transitioning
                ? ResonanceTargetSyncStatus.preempted
                : ResonanceTargetSyncStatus.idle,
        grantId: grantId,
        rejectionReason: rejection,
      );
    }
    return ResonanceSyncState(
      outputRequested: _desired.outputRequested,
      targetsByProduct: Map.unmodifiable(targets),
    );
  }

  /// Reconciles Resonance's fixed owner grants to [targets]. Setting
  /// [outputRequested] false safely idles/releases all currently held grants.
  Future<void> synchronize({
    required bool outputRequested,
    required Iterable<ResonanceOutputTarget> targets,
  }) {
    if (_disposed) return Future<void>.value();
    final nextTargets = {
      for (final target in targets) target.target.key: target,
    };
    if (!outputRequested) {
      for (final request in _requests.values) {
        unawaited(request.cancel());
      }
      _requests.clear();
    } else {
      for (final entry in _requests.entries.toList(growable: false)) {
        if (!nextTargets.containsKey(entry.key)) {
          _requests.remove(entry.key);
          unawaited(entry.value.cancel());
        }
      }
    }
    _reconcileStateSubscriptions(nextTargets);
    // A rejected grant is terminal for this run in the current mode. Runtime
    // refreshes must not silently reclaim a target after Controller or Device
    // has revoked it. Leaving the mode allows a later explicit user entry to
    // request a fresh grant.
    if (outputRequested != _desired.outputRequested) {
      _rejectedTargetKeys.clear();
      _rejections.clear();
    }
    _rejections.removeWhere((key, _) => !nextTargets.containsKey(key));
    _desired = _ResonanceOutputRequest(
      outputRequested: outputRequested,
      targets: nextTargets,
    );
    final work = _tail.then((_) => _reconcile());
    _tail = work.catchError((_) {});
    return work;
  }

  @override
  Future<void> requestIdle({
    int lifecycleId = 0,
    required int contentGeneration,
  }) {
    if (_disposed) return Future<void>.value();
    return Future.wait([
      for (final routed in _grants.values)
        _requestIdleForGrant(
              routed,
              _fences[routed.grant.target.key],
              lifecycleId,
              contentGeneration,
            ) ??
            Future<void>.value(),
    ]).then<void>((_) {});
  }

  Future<void>? _requestIdleForGrant(
    ResonanceRoutedOutputGrant routed,
    _TargetOutputFence? fence,
    int lifecycleId,
    int contentGeneration,
  ) async {
    if (fence == null) return;
    final outcome = await fence.requestIdle(
      lifecycleId,
      contentGeneration,
      () => _router.submitForGrant(routed, DeviceSignalFrame(levels: const {})),
    );
    if (outcome == _IdleFenceOutcome.accepted) return;

    // The route/fence identity check makes a late completion from a released
    // or replaced grant a no-op for the current Device session.
    final key = routed.grant.target.key;
    if (_disposed ||
        !identical(_fences[key], fence) ||
        _grants[key]?.grant.id != routed.grant.id) {
      return;
    }
    _rejectedTargetKeys.add(key);
    _rejections[key] = DeviceOutputRejectionReason.safetyStopFailed;
    _grants.remove(key);
    _fences.remove(key);
    AppLogger().warning(
      '$_tag: idle was not accepted product=${routed.product.storageCode} '
      'target=$key outcome=${outcome.name}',
    );
    _publishGrants();
  }

  @override
  Future<void> submitFrame({
    int lifecycleId = 0,
    required int contentGeneration,
    required ResonancePlaybackFrame frame,
  }) async {
    if (_disposed) return;
    await Future.wait([
      for (final routed in _grants.values)
        _fences[routed.grant.target.key]?.submitFrame(
              lifecycleId,
              contentGeneration,
              () => _router.submitForGrant(
                routed,
                DeviceSignalFrame(
                  levels:
                      routed.product == OmaoProductId.omaoOne
                          ? {
                            WaveformChannel.swing: frame.swing,
                            WaveformChannel.vibration: frame.vibration,
                          }
                          : {WaveformChannel.vibration: frame.mioSuction},
                ),
              ),
            ) ??
            Future<void>.value(),
    ]);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _router.removeRejectedGrantListener(_handleRejectedGrant);
    await Future.wait(
      _stateSubscriptions.values.map((subscription) => subscription.cancel()),
    );
    _stateSubscriptions.clear();
    _desired = const _ResonanceOutputRequest.off();
    final work = _tail.then((_) => _releaseAll());
    _tail = work.catchError((_) {});
    await work;
    await _states.close();
  }

  Future<void> _reconcile() async {
    final desired = _desired;
    AppLogger().info(
      '$_tag: reconcile requested=${desired.outputRequested} '
      'targets=${desired.targets.values.map(_describeTarget).join(',')}',
    );

    for (final entry in _grants.entries.toList(growable: false)) {
      // An owner hand-off is deliberately not a release followed by an
      // acquire. Releasing invalidates the grant before the safety stop has
      // completed; a busy sender can then observe an unavailable target
      // between the two operations. DeviceControlManager owns the atomic
      // preemption path, which performs one safety stop and issues the new
      // owner grant only after that stop succeeds.
      final targetIsRemoved =
          !desired.outputRequested || !desired.targets.containsKey(entry.key);
      if (targetIsRemoved) await _release(entry.key, entry.value);
    }

    if (!desired.outputRequested) return;
    for (final target in desired.targets.values) {
      if (_rejectedTargetKeys.contains(target.target.key)) continue;
      final current = _grants[target.target.key];
      if (current != null) continue;
      final request = _requests.putIfAbsent(
        target.target.key,
        () => _actions.requestOutput(
          logicalDeviceId: target.target.logicalDeviceId,
          connectionSessionId: target.target.connectionSessionId,
          owner: DeviceOutputOwner.resonance,
          requestId: 'resonance-${target.target.key}',
        ),
      );
      _publishState();
      final result = await request.result;
      _requests.remove(target.target.key);
      if (result is! DeviceOutputGranted) {
        if (result is DeviceOutputRejected) {
          _rejections[target.target.key] = result.reason;
        }
        final reason =
            result is DeviceOutputRejected
                ? result.reason.name
                : result.runtimeType.toString();
        AppLogger().warning(
          '$_tag: grant rejected product=${target.product.storageCode} '
          'target=${target.target.key} reason=$reason',
        );
        _publishState();
        continue;
      }

      // The desired state may have changed while Device arbitrated this
      // target. Never make an obsolete grant reachable by a frame producer.
      final latest = _desired;
      if (_disposed ||
          !latest.outputRequested ||
          !latest.targets.containsKey(target.target.key)) {
        await _actions.releaseOutput(result.grant);
        continue;
      }
      _grants[target.target.key] = ResonanceRoutedOutputGrant(
        product: target.product,
        grant: result.grant,
      );
      _fences[target.target.key] = _TargetOutputFence(_idleTimeout);
      _rejections.remove(target.target.key);
      _targetStates[target.product] = DeviceOutputControlState.granted(
        result.grant,
      );
      AppLogger().info(
        '$_tag: grant active product=${target.product.storageCode} '
        'target=${target.target.key}',
      );
      _publishGrants();
    }
  }

  Future<void> _release(String key, ResonanceRoutedOutputGrant routed) async {
    final request = _requests.remove(key);
    if (request != null) await request.cancel();
    // Remove first so a concurrently scheduled frame cannot reach a grant
    // which is being idled and released.
    _grants.remove(key);
    _fences.remove(key);
    _rejections.remove(key);
    _publishGrants();
    // DeviceControlActions.releaseOutput owns the exact-session safety stop.
    // Calling submitIdle here as well would enqueue two BLE stop operations.
    await _actions.releaseOutput(routed.grant);
  }

  Future<void> _releaseAll() async {
    for (final entry in _grants.entries.toList(growable: false)) {
      await _release(entry.key, entry.value);
    }
  }

  void _handleRejectedGrant(DeviceSignalControlTarget target) {
    final routed = _grants.remove(target.key);
    if (routed == null) return;
    _fences.remove(target.key);
    _rejectedTargetKeys.add(target.key);
    _rejections[target.key] = DeviceOutputRejectionReason.policyRejected;
    AppLogger().warning(
      '$_tag: drop rejected grant product=${routed.product.storageCode} '
      'target=${target.key}',
    );
    _publishGrants();
  }

  void _reconcileStateSubscriptions(
    Map<String, ResonanceOutputTarget> targets,
  ) {
    for (final entry in _stateSubscriptions.entries.toList(growable: false)) {
      if (targets.containsKey(entry.key)) continue;
      _stateSubscriptions.remove(entry.key);
      unawaited(entry.value.cancel());
    }
    _targetStates.removeWhere(
      (_, state) => !targets.containsKey(state.target.key),
    );
    for (final target in targets.values) {
      _stateSubscriptions.putIfAbsent(target.target.key, () {
        return _actions
            .watchOutputState(
              logicalDeviceId: target.target.logicalDeviceId,
              connectionSessionId: target.target.connectionSessionId,
            )
            .listen((state) => _handleDeviceState(target, state));
      });
    }
    _publishState();
  }

  void _handleDeviceState(
    ResonanceOutputTarget target,
    DeviceOutputControlState state,
  ) {
    if (_disposed ||
        _desired.targets[target.target.key]?.product != target.product) {
      return;
    }
    _targetStates[target.product] = state;
    final routed = _grants[target.target.key];
    if (routed != null && !state.isActive(routed.grant)) {
      // Remove the producer route before any feature/UI observer sees the
      // revocation. Device owns the physical stop; Resonance only withdraws
      // its now-invalid capability.
      _grants.remove(target.target.key);
      _fences.remove(target.target.key);
      _rejectedTargetKeys.add(target.target.key);
      _rejections[target.target.key] =
          state.status == DeviceOutputControlStatus.unavailable
              ? DeviceOutputRejectionReason.targetUnavailable
              : DeviceOutputRejectionReason.policyRejected;
      AppLogger().warning(
        '$_tag: Device revoked grant product=${target.product.storageCode} '
        'target=${target.target.key} state=${state.status.name}',
      );
      _publishGrants();
    }
    _publishState();
  }

  void _publishGrants() => _router.replaceGrants(_grants.values);

  void _publishState() {
    if (!_disposed && !_states.isClosed) _states.add(state);
  }

  static String _describeTarget(ResonanceOutputTarget target) =>
      '${target.product.storageCode}:${target.target.key}';
}

enum ResonanceTargetSyncStatus {
  idle,
  requesting,
  granted,
  preempted,
  rejected,
  unavailable,
}

/// Read-only Resonance source state: user output intent plus a per-product
/// projection of the exact Device state. It carries no writable grant.
class ResonanceSyncState {
  const ResonanceSyncState({
    required this.outputRequested,
    required this.targetsByProduct,
  });

  final bool outputRequested;
  final Map<OmaoProductId, ResonanceTargetSyncState> targetsByProduct;

  bool isGrantedFor(OmaoProductId product) {
    return targetsByProduct[product]?.status ==
        ResonanceTargetSyncStatus.granted;
  }
}

class ResonanceTargetSyncState {
  const ResonanceTargetSyncState({
    required this.target,
    required this.status,
    this.grantId,
    this.rejectionReason,
  });

  final DeviceSignalControlTarget target;
  final ResonanceTargetSyncStatus status;
  final DeviceOutputGrantId? grantId;
  final DeviceOutputRejectionReason? rejectionReason;
}

@Deprecated('Use ResonanceSyncState.')
typedef ResonanceOutputState = ResonanceSyncState;

class _ResonanceOutputRequest {
  const _ResonanceOutputRequest({
    required this.outputRequested,
    required this.targets,
  });

  const _ResonanceOutputRequest.off()
    : outputRequested = false,
      targets = const <String, ResonanceOutputTarget>{};

  final bool outputRequested;
  final Map<String, ResonanceOutputTarget> targets;
}

/// Serializes each exact target's frames and closes its gate until the idle
/// queued behind old frames has been accepted. Frames that arrive while the
/// gate is closed are intentionally dropped; a later timer tick carries the
/// newest content rather than replaying stale audio.
class _TargetOutputFence {
  _TargetOutputFence(this._idleTimeout);

  final Duration _idleTimeout;
  Future<void> _tail = Future<void>.value();
  var _latestLifecycleId = 0;
  var _latestContentGeneration = 0;
  int? _blockingLifecycleId;
  int? _blockingGeneration;
  Future<_IdleFenceOutcome>? _idleInFlight;

  Future<void> submitFrame(
    int lifecycleId,
    int contentGeneration,
    Future<DeviceOutputSubmissionResult> Function() submit,
  ) {
    if (_isOlder(lifecycleId, contentGeneration)) {
      return Future<void>.value();
    }
    _setLatest(lifecycleId, contentGeneration);
    if (_blockingGeneration != null) return Future<void>.value();
    final work = _tail.then((_) async {
      // A stop or newer content stage may have arrived while this frame was
      // waiting behind an in-flight write. Never replay that stale frame.
      if (_blockingGeneration != null ||
          lifecycleId != _latestLifecycleId ||
          contentGeneration != _latestContentGeneration) {
        return;
      }
      await submit();
    });
    _tail = work.catchError((_) {});
    return work;
  }

  Future<_IdleFenceOutcome> requestIdle(
    int lifecycleId,
    int contentGeneration,
    Future<DeviceOutputSubmissionResult> Function() submit,
  ) {
    final blocked = _blockingGeneration;
    if (blocked != null &&
        _blockingLifecycleId == lifecycleId &&
        blocked >= contentGeneration) {
      return _idleInFlight ?? Future.value(_IdleFenceOutcome.rejected);
    }
    _setLatest(lifecycleId, contentGeneration);
    _blockingLifecycleId = lifecycleId;
    _blockingGeneration = contentGeneration;
    final work = _tail.then((_) async {
      DeviceOutputSubmissionResult result;
      try {
        result = await submit().timeout(_idleTimeout);
      } catch (_) {
        // An exception cannot prove that the peripheral stopped. Keep this
        // target's gate closed and normalize the completion for the playback
        // service; Device/router state owns the failure projection.
        return _IdleFenceOutcome.failed;
      }
      if (_blockingLifecycleId == lifecycleId &&
          _blockingGeneration == contentGeneration &&
          result.isAccepted) {
        _blockingGeneration = null;
        _blockingLifecycleId = null;
        return _IdleFenceOutcome.accepted;
      }
      return _IdleFenceOutcome.rejected;
    });
    _idleInFlight = work;
    _tail = work.then<void>((_) {});
    return work;
  }

  bool _isOlder(int lifecycleId, int contentGeneration) =>
      lifecycleId < _latestLifecycleId ||
      (lifecycleId == _latestLifecycleId &&
          contentGeneration < _latestContentGeneration);

  void _setLatest(int lifecycleId, int contentGeneration) {
    if (_isOlder(lifecycleId, contentGeneration)) return;
    _latestLifecycleId = lifecycleId;
    _latestContentGeneration = contentGeneration;
  }
}

enum _IdleFenceOutcome { accepted, rejected, failed }
