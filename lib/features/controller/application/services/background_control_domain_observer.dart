import 'dart:async';

import '../models/background_control_models.dart';

typedef BackgroundControlDomainWatch =
    Stream<Object?> Function(String logicalDeviceId, int connectionSessionId);

/// Triggers a fresh overlay projection without relying on a Flutter frame.
/// Subscriptions are limited to exact sessions currently present in the window.
class BackgroundControlDomainObserver {
  BackgroundControlDomainObserver({
    required BackgroundControlDomainWatch watchDomain,
    required void Function() onChanged,
  }) : _watchDomain = watchDomain,
       _onChanged = onChanged;

  final BackgroundControlDomainWatch _watchDomain;
  final void Function() _onChanged;
  final Map<(String, int), StreamSubscription<Object?>> _subscriptions = {};
  Timer? _pendingRefresh;
  bool _disposed = false;

  void updateProducts(List<BackgroundControlProduct> products) {
    if (_disposed) return;
    final desired = <(String, int)>{
      for (final product in products)
        if (product.logicalDeviceId != null &&
            product.connectionSessionId != null)
          (product.logicalDeviceId!, product.connectionSessionId!),
    };
    if (desired.length != _subscriptions.length ||
        desired.any((key) => !_subscriptions.containsKey(key))) {
      _pendingRefresh?.cancel();
      _pendingRefresh = null;
    }
    for (final key in _subscriptions.keys.toList()) {
      if (!desired.contains(key)) {
        final subscription = _subscriptions.remove(key)!;
        unawaited(subscription.cancel());
      }
    }
    for (final key in desired) {
      if (_subscriptions.containsKey(key)) continue;
      _subscriptions[key] = _watchDomain(key.$1, key.$2).listen(
        (_) {
          if (_disposed || !_subscriptions.containsKey(key)) return;
          // Run after stream delivery so Riverpod has observed the same domain
          // event before the overlay forces a fresh projection read.
          _pendingRefresh ??= Timer(Duration.zero, () {
            _pendingRefresh = null;
            if (!_disposed && _subscriptions.isNotEmpty) _onChanged();
          });
        },
        onError: (Object error, StackTrace stackTrace) {},
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pendingRefresh?.cancel();
    for (final subscription in _subscriptions.values) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }
}
