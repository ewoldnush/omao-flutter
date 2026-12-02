import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_control_target.dart';
import '../providers/signal_providers.dart';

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
class ResonanceOutputCoordinator {
  static const _tag = 'ResonanceOutputCoordinator';

  ResonanceOutputCoordinator({
    required DeviceControlActions actions,
    required ResonanceSignalOutputRouter router,
  }) : _actions = actions,
       _router = router;

  final DeviceControlActions _actions;
  final ResonanceSignalOutputRouter _router;
  final Map<String, ResonanceRoutedOutputGrant> _grants = {};

  _ResonanceOutputRequest _desired = const _ResonanceOutputRequest.off();
  Future<void> _tail = Future<void>.value();
  var _disposed = false;

  /// Reconciles grants to [targets]. A null [owner] safely idles/releases all
  /// currently held grants.
  Future<void> synchronize({
    required DeviceOutputOwner? owner,
    required Iterable<ResonanceOutputTarget> targets,
  }) {
    if (_disposed) return Future<void>.value();
    _desired = _ResonanceOutputRequest(
      owner: owner,
      targets: {for (final target in targets) target.target.key: target},
    );
    final work = _tail.then((_) => _reconcile());
    _tail = work.catchError((_) {});
    return work;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _desired = const _ResonanceOutputRequest.off();
    final work = _tail.then((_) => _releaseAll());
    _tail = work.catchError((_) {});
    await work;
  }

  Future<void> _reconcile() async {
    final desired = _desired;
    final desiredOwner = desired.owner;
    AppLogger().info(
      '$_tag: reconcile owner=${desiredOwner?.name ?? 'none'} '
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
          desiredOwner == null || !desired.targets.containsKey(entry.key);
      if (targetIsRemoved) await _release(entry.key, entry.value);
    }

    if (desiredOwner == null) return;
    for (final target in desired.targets.values) {
      final current = _grants[target.target.key];
      if (current?.grant.owner == desiredOwner) continue;
      final result = await _actions.acquireOutput(
        target: target.target,
        owner: desiredOwner,
      );
      if (result is! DeviceOutputGranted) {
        final reason =
            result is DeviceOutputRejected
                ? result.reason.name
                : result.runtimeType.toString();
        AppLogger().warning(
          '$_tag: grant rejected product=${target.product.storageCode} '
          'target=${target.target.key} owner=${desiredOwner.name} reason=$reason',
        );
        continue;
      }

      // The desired state may have changed while Device arbitrated this
      // target. Never make an obsolete grant reachable by a frame producer.
      final latest = _desired;
      if (_disposed ||
          latest.owner != desiredOwner ||
          !latest.targets.containsKey(target.target.key)) {
        await _actions.releaseOutput(result.grant);
        continue;
      }
      _grants[target.target.key] = ResonanceRoutedOutputGrant(
        product: target.product,
        grant: result.grant,
      );
      AppLogger().info(
        '$_tag: grant active product=${target.product.storageCode} '
        'target=${target.target.key} owner=${desiredOwner.name}',
      );
      _publishGrants();
    }
  }

  Future<void> _release(String key, ResonanceRoutedOutputGrant routed) async {
    // Remove first so a concurrently scheduled frame cannot reach a grant
    // which is being idled and released.
    _grants.remove(key);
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

  void _publishGrants() => _router.replaceGrants(_grants.values);

  static String _describeTarget(ResonanceOutputTarget target) =>
      '${target.product.storageCode}:${target.target.key}';
}

class _ResonanceOutputRequest {
  const _ResonanceOutputRequest({required this.owner, required this.targets});

  const _ResonanceOutputRequest.off()
    : owner = null,
      targets = const <String, ResonanceOutputTarget>{};

  final DeviceOutputOwner? owner;
  final Map<String, ResonanceOutputTarget> targets;
}
