import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/services/background_control_domain_observer.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

BackgroundControlProduct _product(int session) => BackgroundControlProduct(
  productId: OmaoProductId.omaoMio,
  displayName: 'MIO',
  connectionStatus: DeviceConnectionStatus.connected,
  logicalDeviceId: 'mio',
  connectionSessionId: session,
  canControl: true,
  channels: const [],
);

void main() {
  test('controller.background-window.domain-events.coalesces-refreshes', () {
    fakeAsync((clock) {
      final events = StreamController<Object?>.broadcast(sync: true);
      var refreshes = 0;
      final observer = BackgroundControlDomainObserver(
        watchDomain: (_, __) => events.stream,
        onChanged: () => refreshes++,
      );
      try {
        observer.updateProducts([_product(1)]);
        events.add(null);
        events.add(null);
        clock.elapse(Duration.zero);
        expect(refreshes, 1);
      } finally {
        observer.dispose();
        unawaited(events.close());
        clock.flushMicrotasks();
      }
    });
  });

  test('controller.background-window.reconnect.rejects-stale-refresh', () {
    fakeAsync((clock) {
      final first = StreamController<Object?>.broadcast(sync: true);
      final second = StreamController<Object?>.broadcast(sync: true);
      var refreshes = 0;
      final observer = BackgroundControlDomainObserver(
        watchDomain:
            (_, session) => session == 1 ? first.stream : second.stream,
        onChanged: () => refreshes++,
      );
      try {
        observer.updateProducts([_product(1)]);
        first.add(null);
        observer.updateProducts([_product(2)]);
        clock.elapse(Duration.zero);
        expect(refreshes, 0);
        first.add(null);
        second.add(null);
        clock.elapse(Duration.zero);
        expect(refreshes, 1);
      } finally {
        observer.dispose();
        unawaited(first.close());
        unawaited(second.close());
        clock.flushMicrotasks();
      }
    });
  });

  test('controller.background-window.close.cancels-pending-refresh', () {
    fakeAsync((clock) {
      final events = StreamController<Object?>.broadcast(sync: true);
      var refreshes = 0;
      final observer = BackgroundControlDomainObserver(
        watchDomain: (_, __) => events.stream,
        onChanged: () => refreshes++,
      );
      try {
        observer.updateProducts([_product(1)]);
        events.add(null);
        observer.dispose();
        clock.elapse(Duration.zero);
        expect(refreshes, 0);
      } finally {
        observer.dispose();
        unawaited(events.close());
        clock.flushMicrotasks();
      }
    });
  });
}
