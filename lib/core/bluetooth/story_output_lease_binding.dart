import 'package:riverpod/riverpod.dart';

import 'ble_signal_arbitrator.dart';

/// Stable hand-off point between the signal-mode coordinator and the
/// provider-owned Story bridge. It intentionally owns no BLE output itself.
class StoryOutputLeaseBinding {
  BleOutputLease? _lease;
  void Function(BleOutputLease? lease)? _consumer;

  void update(BleOutputLease? lease) {
    _lease = lease;
    _consumer?.call(lease);
  }

  void attach(void Function(BleOutputLease? lease) consumer) {
    _consumer = consumer;
    consumer(_lease);
  }

  void detach(void Function(BleOutputLease? lease) consumer) {
    if (identical(_consumer, consumer)) _consumer = null;
  }
}

/// The Story bridge is app-lifetime scoped, while its provider may rebuild
/// across user-storage changes. Keeping the lease binding independent avoids a
/// circular dependency between the signal and Story provider graphs.
final storyOutputLeaseBindingProvider = Provider<StoryOutputLeaseBinding>((
  ref,
) {
  return StoryOutputLeaseBinding();
});
