import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_connection_status.dart';
import '../models/background_control_models.dart';
import 'background_control_bridge.dart';

/// Membership and click dispatch for one activation of the shared window.
/// The owning coordinator supplies current projections and the existing
/// Controller intensity operation; this class never owns a Device grant.
class BackgroundControlWindowSession {
  BackgroundControlWindowSession({
    required this.sessionGeneration,
    required this.activationGeneration,
    required List<BackgroundControlProduct> initialProducts,
    required List<BackgroundControlProduct> Function() readProducts,
    required bool Function() isLeaseCurrent,
    required bool Function(BackgroundControlChannelLevel action) applyIntensity,
    required BackgroundControlBridge bridge,
  }) : _isLeaseCurrent = isLeaseCurrent,
       _readProducts = readProducts,
       _applyIntensity = applyIntensity,
       _bridge = bridge {
    if (sessionGeneration < 0 || activationGeneration <= 0) {
      throw ArgumentError('Invalid window session identity');
    }
    for (final product in initialProducts) {
      if (product.connectionStatus == DeviceConnectionStatus.connected) {
        _members[product.productId] = product;
      }
    }
    if (_members.isEmpty) throw ArgumentError('No connected products');
  }

  final int sessionGeneration;
  final int activationGeneration;
  final bool Function() _isLeaseCurrent;
  final List<BackgroundControlProduct> Function() _readProducts;
  final bool Function(BackgroundControlChannelLevel action) _applyIntensity;
  final BackgroundControlBridge _bridge;
  final Map<OmaoProductId, BackgroundControlProduct> _members = {};
  bool _closed = false;

  bool get isCurrent => !_closed && _isLeaseCurrent();

  /// Record every observed connection, including changes while show is pending.
  void observeProducts() => updateProducts(_readProducts());

  /// Add newly connected products; existing members remain even if offline.
  void updateProducts(List<BackgroundControlProduct> products) {
    if (!isCurrent) return;
    final incoming = {
      for (final product in products) product.productId: product,
    };
    for (final id in _members.keys.toList()) {
      final next = incoming[id];
      if (next != null) {
        _members[id] = next;
      } else {
        final previous = _members[id]!;
        _members[id] = BackgroundControlProduct(
          productId: id,
          displayName: previous.displayName,
          connectionStatus: DeviceConnectionStatus.disconnected,
          canControl: false,
          disabledReason: BackgroundControlDisabledReason.connectionNotReady,
          channels: const [],
        );
      }
    }
    for (final product in products) {
      if (product.connectionStatus == DeviceConnectionStatus.connected) {
        _members.putIfAbsent(product.productId, () => product);
      }
    }
  }

  BackgroundControlSnapshot snapshot() {
    if (!isCurrent) throw StateError('Window session is no longer current');
    updateProducts(_readProducts());
    // Stable product order, independent of connection or entry order.
    final products = [
      for (final id in [OmaoProductId.omaoOne, OmaoProductId.omaoMio])
        if (_members[id] case final product?) product,
    ];
    return BackgroundControlSnapshot(
      sessionGeneration: sessionGeneration,
      activationGeneration: activationGeneration,
      products: products,
    );
  }

  /// Rejects stale identity without affecting any device. A rejected action
  /// for this live window still receives a forced snapshot synchronization.
  Future<bool> handleChannelLevel(BackgroundControlChannelLevel action) {
    if (!isCurrent ||
        action.sessionGeneration != sessionGeneration ||
        action.activationGeneration != activationGeneration) {
      return Future.value(false);
    }
    updateProducts(_readProducts());
    final product = _members[action.productId];
    final allowed =
        product != null &&
        product.canControl &&
        product.connectionStatus == DeviceConnectionStatus.connected &&
        product.logicalDeviceId == action.logicalDeviceId &&
        product.connectionSessionId == action.connectionSessionId &&
        product.channels.any((channel) => channel.channel == action.channel);
    final accepted = allowed && _applyIntensity(action);
    return _bridge.synchronizeAction(
      sessionGeneration: sessionGeneration,
      activationGeneration: activationGeneration,
      accepted: accepted,
      isCurrent: () => isCurrent,
      latestSnapshot: snapshot,
    );
  }

  Future<bool> rejectChannelLevel(BackgroundControlChannelLevel action) {
    if (!isCurrent ||
        action.sessionGeneration != sessionGeneration ||
        action.activationGeneration != activationGeneration) {
      return Future.value(false);
    }
    return _bridge.synchronizeAction(
      sessionGeneration: sessionGeneration,
      activationGeneration: activationGeneration,
      accepted: false,
      isCurrent: () => isCurrent,
      latestSnapshot: snapshot,
    );
  }

  void close() {
    _closed = true;
    _members.clear();
  }
}
