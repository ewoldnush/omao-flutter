import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/platform/background_device_control_bridge.dart'
    show BackgroundDeviceControlBridge;
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/background_control_bridge.dart';
import 'package:omao_app/features/controller/application/services/background_control_coordinator.dart';
import 'package:omao_app/features/controller/application/services/background_control_window_session.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/background_control');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'controller.background-window.invalidation.reports-and-recovers',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      final bridge = BackgroundControlBridge(transport);
      final failures = <BackgroundControlFailure>[];
      var hides = 0;
      late BackgroundControlCoordinator coordinator;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'isOverlayPermissionGranted':
          case 'showFloatingWindow':
          case 'syncFloatingUi':
            return true;
          case 'moveAppToBackground':
            coordinator.applicationBackgrounded();
            return null;
          case 'hideFloatingWindow':
            hides++;
            return null;
        }
        return null;
      });
      final products = [
        BackgroundControlProduct(
          productId: OmaoProductId.omaoMio,
          displayName: 'MIO',
          connectionStatus: DeviceConnectionStatus.connected,
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
          canControl: true,
          channels: [],
        ),
      ];
      coordinator = BackgroundControlCoordinator(
        bridge: bridge,
        createSession:
            (activation) => BackgroundControlWindowSession(
              sessionGeneration: 1,
              activationGeneration: activation,
              initialProducts: products,
              readProducts: () => products,
              isLeaseCurrent: () => true,
              applyIntensity: (_) => true,
              bridge: bridge,
            ),
        isLeaseCurrent: () => true,
        onState: (_) {},
        onFailure: failures.add,
      );
      addTearDown(coordinator.dispose);
      Future<bool> invalidate(int activation, String reason) async {
        final result = Completer<bool>();
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('onFloatingWindowInvalidated', {
              'sessionGeneration': 1,
              'activationGeneration': activation,
              'reason': reason,
            }),
          ),
          (reply) =>
              result.complete(channel.codec.decodeEnvelope(reply!) as bool),
        );
        return result.future;
      }

      final cases = [
        ('permissionRevoked', BackgroundControlFailure.permissionRevoked),
        ('windowDetached', BackgroundControlFailure.windowUnavailable),
        ('windowOperationFailed', BackgroundControlFailure.synchronization),
      ];
      for (final (reason, expected) in cases) {
        await coordinator.requestEnable();
        expect(coordinator.state.phase, BackgroundControlPhase.on);
        final activation = coordinator.activationGeneration!;
        expect(await invalidate(activation + 1, reason), isFalse);
        expect(coordinator.state.phase, BackgroundControlPhase.on);
        expect(await invalidate(activation, reason), isTrue);
        expect(coordinator.state.phase, BackgroundControlPhase.off);
        expect(failures.last, expected);
      }
      expect(failures, hasLength(3));
      expect(hides, 3);
      await coordinator.requestEnable();
      expect(coordinator.state.phase, BackgroundControlPhase.on);
      await coordinator.close();
    },
  );


  test(
    'controller.background-coordinator.lifecycle.background-then-foreground-closes',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      final bridge = BackgroundControlBridge(transport);
      final backgroundRequest = Completer<Object?>();
      final requested = Completer<void>();
      var hides = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'isOverlayPermissionGranted':
          case 'showFloatingWindow':
          case 'syncFloatingUi':
            return true;
          case 'moveAppToBackground':
            requested.complete();
            return backgroundRequest.future;
          case 'hideFloatingWindow':
            hides++;
            return null;
        }
        return null;
      });
      final products = [
        BackgroundControlProduct(
          productId: OmaoProductId.omaoMio,
          displayName: 'MIO',
          connectionStatus: DeviceConnectionStatus.connected,
          logicalDeviceId: 'mio',
          connectionSessionId: 7,
          canControl: true,
          channels: [
            BackgroundControlChannel(
              channel: WaveformChannel.vibration,
              intensity: 0,
              controlStatus: PresetControlStatus.idle,
            ),
          ],
        ),
      ];
      var applied = 0;
      final coordinator = BackgroundControlCoordinator(
        bridge: bridge,
        createSession:
            (activation) => BackgroundControlWindowSession(
              sessionGeneration: 1,
              activationGeneration: activation,
              initialProducts: products,
              readProducts: () => products,
              isLeaseCurrent: () => true,
              applyIntensity: (_) {
                applied++;
                return true;
              },
              bridge: bridge,
            ),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      Future<void> visibility(String value) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('onFloatingHostVisibilityChanged', {
              'sessionGeneration': 1,
              'activationGeneration': 1,
              'visibility': value,
            }),
          ),
          (_) {},
        );
      }

      final enabling = coordinator.requestEnable();
      await requested.future;
      expect(coordinator.state.phase, BackgroundControlPhase.activating);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onChannelLevelChanged', {
            'sessionGeneration': 1,
            'activationGeneration': 1,
            'productId': 'omao_mio',
            'logicalDeviceId': 'mio',
            'connectionSessionId': 7,
            'channel': 'vibration',
            'intensity': 33,
          }),
        ),
        (_) {},
      );
      expect(applied, 0);
      await visibility('background');
      backgroundRequest.complete(null);
      await enabling;
      expect(coordinator.state.phase, BackgroundControlPhase.on);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onChannelLevelChanged', {
            'sessionGeneration': 1,
            'activationGeneration': 1,
            'productId': 'omao_mio',
            'logicalDeviceId': 'mio',
            'connectionSessionId': 7,
            'channel': 'vibration',
            'intensity': 33,
          }),
        ),
        (_) {},
      );
      expect(applied, 1);
      await visibility('foreground');
      expect(coordinator.state.phase, BackgroundControlPhase.off);
      expect(hides, 1);
    },
  );

  test('controller.background-coordinator.activation.permission-and-window-share-generation', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport);
    var checks = 0;
    final shownActivations = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted': return ++checks >= 3;
        case 'showFloatingWindow':
          shownActivations.add((call.arguments as Map)['activationGeneration'] as int);
          return false;
        default: return null;
      }
    });
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoMio, displayName: 'MIO',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'mio', connectionSessionId: 1, canControl: true, channels: [],
    )];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 7, activationGeneration: activation,
        initialProducts: products, readProducts: () => products,
        isLeaseCurrent: () => true, applyIntensity: (_) => true, bridge: bridge,
      ),
      isLeaseCurrent: () => true, onState: (_) {},
    );
    addTearDown(coordinator.dispose);
    await coordinator.requestEnable();
    expect(coordinator.activationGeneration, 1);
    await coordinator.close();
    expect(coordinator.activationGeneration, isNull);
    await coordinator.requestEnable();
    expect(coordinator.activationGeneration, 2);
    expect(coordinator.state.phase, BackgroundControlPhase.awaitingPermissionConfirmation);
    await coordinator.confirmPermission();
    expect(shownActivations, [2]);
    expect(coordinator.activationGeneration, isNull);
  });

  test('controller.background-coordinator.early-background.completed-activation', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport);
    final shown = Completer<Object?>();
    final showStarted = Completer<void>();
    var moves = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted': return true;
        case 'showFloatingWindow': showStarted.complete(); return shown.future;
        case 'syncFloatingUi': return true;
        case 'moveAppToBackground': moves++; return null;
        default: return null;
      }
    });
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoMio, displayName: 'MIO',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'mio', connectionSessionId: 1, canControl: true, channels: [],
    )];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 1, activationGeneration: activation,
        initialProducts: products, readProducts: () => products,
        isLeaseCurrent: () => true, applyIntensity: (_) => true, bridge: bridge,
      ),
      isLeaseCurrent: () => true, onState: (_) {},
    );
    addTearDown(coordinator.dispose);
    final enabling = coordinator.requestEnable();
    await showStarted.future;
    await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(
      const MethodCall('onFloatingHostVisibilityChanged', {
        'sessionGeneration': 1, 'activationGeneration': 1, 'visibility': 'background',
      }),
    ), (_) {});
    shown.complete(true);
    await enabling;
    expect(moves, 1);
    expect(coordinator.state.phase, BackgroundControlPhase.on);
  });

  test('controller.background-coordinator.early-return.rejects-late-show', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport);
    final shown = Completer<Object?>();
    final showStarted = Completer<void>();
    var moves = 0;
    var hides = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted': return true;
        case 'showFloatingWindow': showStarted.complete(); return shown.future;
        case 'moveAppToBackground': moves++; return null;
        case 'hideFloatingWindow': hides++; return null;
        default: return true;
      }
    });
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoOne, displayName: 'ONE',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'one', connectionSessionId: 1, canControl: true, channels: [],
    )];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 1, activationGeneration: activation,
        initialProducts: products, readProducts: () => products,
        isLeaseCurrent: () => true, applyIntensity: (_) => true, bridge: bridge,
      ),
      isLeaseCurrent: () => true, onState: (_) {},
    );
    addTearDown(coordinator.dispose);
    Future<void> visibility(String value) => messenger.handlePlatformMessage(
      channel.name, channel.codec.encodeMethodCall(MethodCall('onFloatingHostVisibilityChanged', {
        'sessionGeneration': 1, 'activationGeneration': 1, 'visibility': value,
      })), (_) {},
    );
    final enabling = coordinator.requestEnable();
    await showStarted.future;
    await visibility('background');
    final returned = visibility('foreground');
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.state.phase, BackgroundControlPhase.closing);
    shown.complete(true);
    await returned;
    await enabling;
    expect(coordinator.state.phase, BackgroundControlPhase.off);
    expect(moves, 0);
    expect(hides, 1);
  });

  test('controller.background-coordinator.lifecycle.hidden-during-show-cancels-on-resume', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport);
    final shown = Completer<Object?>();
    final showStarted = Completer<void>();
    var moves = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted': return true;
        case 'showFloatingWindow': showStarted.complete(); return shown.future;
        case 'moveAppToBackground': moves++; return null;
        case 'hideFloatingWindow': return null;
        default: return true;
      }
    });
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoMio, displayName: 'MIO',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'mio', connectionSessionId: 1, canControl: true, channels: [],
    )];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 1, activationGeneration: activation,
        initialProducts: products, readProducts: () => products,
        isLeaseCurrent: () => true, applyIntensity: (_) => true, bridge: bridge,
      ),
      isLeaseCurrent: () => true, onState: (_) {},
    );
    addTearDown(coordinator.dispose);
    final enabling = coordinator.requestEnable();
    await showStarted.future;
    coordinator.applicationBackgrounded();
    final returned = coordinator.applicationResumed();
    expect(coordinator.state.phase, BackgroundControlPhase.closing);
    shown.complete(true);
    await returned;
    await enabling;
    expect(coordinator.state.phase, BackgroundControlPhase.off);
    expect(moves, 0);
  });

  test('controller.background-coordinator.show.retains-transient-product', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport);
    final shown = Completer<Object?>();
    final showStarted = Completer<void>();
    final moving = Completer<void>();
    final move = Completer<Object?>();
    final snapshots = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted': return true;
        case 'showFloatingWindow': showStarted.complete(); return shown.future;
        case 'syncFloatingUi':
          snapshots.add(Map<Object?, Object?>.from(call.arguments as Map));
          return true;
        case 'moveAppToBackground': moving.complete(); return move.future;
        default: return null;
      }
    });
    BackgroundControlProduct product(OmaoProductId id, bool connected) =>
        BackgroundControlProduct(
          productId: id, displayName: id.name,
          connectionStatus: connected ? DeviceConnectionStatus.connected : DeviceConnectionStatus.disconnected,
          logicalDeviceId: connected ? id.name : null,
          connectionSessionId: connected ? 1 : null,
          canControl: connected,
          disabledReason: connected ? null : BackgroundControlDisabledReason.connectionNotReady,
          channels: [],
        );
    var products = [product(OmaoProductId.omaoOne, true), product(OmaoProductId.omaoMio, false)];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 1, activationGeneration: activation,
        initialProducts: products, readProducts: () => products,
        isLeaseCurrent: () => true, applyIntensity: (_) => true, bridge: bridge,
      ),
      isLeaseCurrent: () => true, onState: (_) {},
    );
    addTearDown(coordinator.dispose);
    final enabling = coordinator.requestEnable();
    await showStarted.future;
    products = [product(OmaoProductId.omaoOne, true), product(OmaoProductId.omaoMio, true)];
    coordinator.productsChanged();
    products = [product(OmaoProductId.omaoOne, true), product(OmaoProductId.omaoMio, false)];
    coordinator.productsChanged();
    expect(snapshots, isEmpty);
    shown.complete(true);
    await moving.future;
    final members = snapshots.single['products'] as List;
    expect(members, hasLength(2));
    final mio = members.cast<Map>().singleWhere((p) => p['productId'] == 'omao_mio');
    expect(mio['connectionStatus'], 'disconnected');
    expect(mio['logicalDeviceId'], isNull);
    final closing = coordinator.close();
    move.complete(null);
    await closing;
    await enabling;
  });

  test('controller.background-coordinator.initial-sync.reports-failure-and-cleans-window', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport);
    var hides = 0;
    var moves = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted':
        case 'showFloatingWindow': return true;
        case 'syncFloatingUi': return false;
        case 'hideFloatingWindow': hides++; return null;
        case 'moveAppToBackground': moves++; return null;
        default: return null;
      }
    });
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoMio,
      displayName: 'MIO',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'mio',
      connectionSessionId: 1,
      canControl: true,
      channels: [],
    )];
    final failures = <BackgroundControlFailure>[];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 1,
        activationGeneration: activation,
        initialProducts: products,
        readProducts: () => products,
        isLeaseCurrent: () => true,
        applyIntensity: (_) => true,
        bridge: bridge,
      ),
      isLeaseCurrent: () => true,
      onState: (_) {},
      onFailure: failures.add,
    );
    addTearDown(coordinator.dispose);
    await coordinator.requestEnable();
    expect(failures, [BackgroundControlFailure.synchronization]);
    expect(hides, 1);
    expect(moves, 0);
    expect(coordinator.state.phase, BackgroundControlPhase.off);
  });

  test('controller.background-coordinator.initial-sync.cancel-ignores-late-failure', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport);
    final sync = Completer<Object?>();
    final syncStarted = Completer<void>();
    var hides = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted':
        case 'showFloatingWindow': return true;
        case 'syncFloatingUi': syncStarted.complete(); return sync.future;
        case 'hideFloatingWindow': hides++; return null;
        default: return null;
      }
    });
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoMio,
      displayName: 'MIO',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'mio',
      connectionSessionId: 1,
      canControl: true,
      channels: [],
    )];
    final failures = <BackgroundControlFailure>[];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 1,
        activationGeneration: activation,
        initialProducts: products,
        readProducts: () => products,
        isLeaseCurrent: () => true,
        applyIntensity: (_) => true,
        bridge: bridge,
      ),
      isLeaseCurrent: () => true,
      onState: (_) {},
      onFailure: failures.add,
    );
    addTearDown(coordinator.dispose);
    final enabling = coordinator.requestEnable();
    await syncStarted.future;
    final closing = coordinator.close();
    sync.complete(false);
    await closing;
    await enabling;
    expect(failures, isEmpty);
    expect(hides, 1);
    expect(coordinator.state.phase, BackgroundControlPhase.off);
  });

  test(
    'controller.background-coordinator.close.waits-for-inflight-sync',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      final bridge = BackgroundControlBridge(transport);
      final move = Completer<Object?>();
      final moving = Completer<void>();
      final syncStarted = Completer<void>();
      final pendingSync = Completer<Object?>();
      var syncs = 0;
      var hides = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'isOverlayPermissionGranted':
          case 'showFloatingWindow':
            return true;
          case 'syncFloatingUi':
            if (++syncs == 1) return true;
            syncStarted.complete();
            return pendingSync.future;
          case 'moveAppToBackground':
            moving.complete();
            return move.future;
          case 'hideFloatingWindow':
            hides++;
            return null;
        }
        return null;
      });
      final products = [
        BackgroundControlProduct(
          productId: OmaoProductId.omaoMio,
          displayName: 'MIO',
          connectionStatus: DeviceConnectionStatus.connected,
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
          canControl: true,
          channels: [],
        ),
      ];
      final coordinator = BackgroundControlCoordinator(
        bridge: bridge,
        createSession:
            (activation) => BackgroundControlWindowSession(
              sessionGeneration: 1,
              activationGeneration: activation,
              initialProducts: products,
              readProducts: () => products,
              isLeaseCurrent: () => true,
              applyIntensity: (_) => true,
              bridge: bridge,
            ),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      final enabling = coordinator.requestEnable();
      await moving.future;
      coordinator.productsChanged();
      await syncStarted.future;
      final closing = coordinator.close();
      await Future<void>.delayed(Duration.zero);
      expect(hides, 0);
      pendingSync.complete(true);
      await closing;
      expect(hides, 1);
      move.complete(null);
      await enabling;
      expect(coordinator.state.phase, BackgroundControlPhase.off);
    },
  );

  test('controller.background-coordinator.cleanup.late-hide-success-clears-block', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport, operationTimeout: const Duration(milliseconds: 20));
    final move = Completer<Object?>();
    final moving = Completer<void>();
    final hide = Completer<Object?>();
    var hides = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted':
        case 'showFloatingWindow':
        case 'syncFloatingUi': return true;
        case 'moveAppToBackground': moving.complete(); return move.future;
        case 'hideFloatingWindow': hides++; return hide.future;
      }
      return null;
    });
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoMio, displayName: 'MIO',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'mio', connectionSessionId: 1, canControl: true, channels: [],
    )];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 1, activationGeneration: activation,
        initialProducts: products, readProducts: () => products,
        isLeaseCurrent: () => true, applyIntensity: (_) => true, bridge: bridge,
      ),
      isLeaseCurrent: () => true, onState: (_) {},
    );
    addTearDown(coordinator.dispose);
    final enabling = coordinator.requestEnable();
    await moving.future;
    await coordinator.close();
    expect(coordinator.state.phase, BackgroundControlPhase.cleanupFailed);
    expect(hides, 1);
    hide.complete(null);
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.state.phase, BackgroundControlPhase.off);
    move.complete(null);
    await enabling;
    expect(hides, 1);
  });

  test('controller.background-coordinator.cleanup.late-invalidation-success-clears-block', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport, operationTimeout: const Duration(milliseconds: 20));
    final invalidation = Completer<Object?>();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'invalidateSession');
      calls++;
      return invalidation.future;
    });
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (_) => throw StateError('no window expected'),
      isLeaseCurrent: () => false,
      onState: (_) {},
    );
    addTearDown(coordinator.dispose);
    await coordinator.terminateSession(1);
    expect(coordinator.state.phase, BackgroundControlPhase.cleanupFailed);
    invalidation.complete(null);
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.state.phase, BackgroundControlPhase.off);
    expect(calls, 1);
  });

  test('controller.background-coordinator.cleanup.retry-joins-inflight-hide', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport, operationTimeout: const Duration(milliseconds: 20));
    final move = Completer<Object?>();
    final moving = Completer<void>();
    final hide = Completer<Object?>();
    var hides = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted':
        case 'showFloatingWindow':
        case 'syncFloatingUi': return true;
        case 'moveAppToBackground': moving.complete(); return move.future;
        case 'hideFloatingWindow': hides++; return hide.future;
      }
      return null;
    });
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoMio, displayName: 'MIO',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'mio', connectionSessionId: 1, canControl: true, channels: [],
    )];
    final coordinator = BackgroundControlCoordinator(
      bridge: bridge,
      createSession: (activation) => BackgroundControlWindowSession(
        sessionGeneration: 1, activationGeneration: activation,
        initialProducts: products, readProducts: () => products,
        isLeaseCurrent: () => true, applyIntensity: (_) => true, bridge: bridge,
      ),
      isLeaseCurrent: () => true, onState: (_) {},
    );
    addTearDown(coordinator.dispose);
    final enabling = coordinator.requestEnable();
    await moving.future;
    await coordinator.close();
    expect(coordinator.state.phase, BackgroundControlPhase.cleanupFailed);
    final retry = coordinator.close();
    await Future<void>.delayed(Duration.zero);
    expect(hides, 1);
    hide.complete(null);
    await retry;
    expect(coordinator.state.phase, BackgroundControlPhase.off);
    move.complete(null);
    await enabling;
    expect(hides, 1);
  });

  test(
    'controller.background-coordinator.permission.cancel-resets-phase',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      final coordinator = BackgroundControlCoordinator(
        bridge: BackgroundControlBridge(transport),
        createSession: (_) => throw StateError('no window expected'),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      await coordinator.requestEnable();
      expect(
        coordinator.state.phase,
        BackgroundControlPhase.awaitingPermissionConfirmation,
      );
      await coordinator.permissionHostDestroyed();
      expect(coordinator.state.phase, BackgroundControlPhase.off);
    },
  );

  test(
    'controller.background-coordinator.permission.late-result-does-not-reopen',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      final permission = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (_) => permission.future);
      final coordinator = BackgroundControlCoordinator(
        bridge: BackgroundControlBridge(transport),
        createSession:
            (_) => throw StateError('cancelled attempt created window'),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      final enabling = coordinator.requestEnable();
      await Future<void>.delayed(Duration.zero);
      await coordinator.close();
      permission.complete(true);
      await enabling;
      expect(coordinator.state.phase, BackgroundControlPhase.off);
    },
  );

  test(
    'controller.background-coordinator.permission.denial-on-return-resets',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isOverlayPermissionGranted') return false;
        return null;
      });
      final coordinator = BackgroundControlCoordinator(
        bridge: BackgroundControlBridge(transport),
        createSession: (_) => throw StateError('permission denied'),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      await coordinator.requestEnable();
      await coordinator.confirmPermission();
      expect(
        coordinator.state.phase,
        BackgroundControlPhase.awaitingSystemPermission,
      );
      await coordinator.applicationResumed();
      expect(coordinator.state.phase, BackgroundControlPhase.off);
    },
  );

  test(
    'controller.background-coordinator.permission.granted-before-confirm-skips-settings',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      final bridge = BackgroundControlBridge(transport);
      var checks = 0;
      var settings = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isOverlayPermissionGranted') return ++checks > 1;
        if (call.method == 'openOverlayPermissionSettings') settings++;
        if (call.method == 'showFloatingWindow') return false;
        return null;
      });
      final products = [
        BackgroundControlProduct(
          productId: OmaoProductId.omaoMio,
          displayName: 'MIO',
          connectionStatus: DeviceConnectionStatus.connected,
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
          canControl: true,
          channels: [],
        ),
      ];
      final coordinator = BackgroundControlCoordinator(
        bridge: bridge,
        createSession:
            (activation) => BackgroundControlWindowSession(
              sessionGeneration: 1,
              activationGeneration: activation,
              initialProducts: products,
              readProducts: () => products,
              isLeaseCurrent: () => true,
              applyIntensity: (_) => true,
              bridge: bridge,
            ),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      await coordinator.requestEnable();
      await coordinator.confirmPermission();
      expect(checks, 2);
      expect(settings, 0);
      expect(coordinator.state.phase, BackgroundControlPhase.off);
    },
  );

  test(
    'controller.background-coordinator.entry-replaced.cancels-permission-wait',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      var entryCurrent = true;
      final coordinator = BackgroundControlCoordinator(
        bridge: BackgroundControlBridge(transport),
        createSession: (_) => throw StateError('stale entry created window'),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      await coordinator.requestEnable(entryIsCurrent: () => entryCurrent);
      expect(
        coordinator.state.phase,
        BackgroundControlPhase.awaitingPermissionConfirmation,
      );
      entryCurrent = false;
      coordinator.productsChanged();
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.state.phase, BackgroundControlPhase.off);
    },
  );

  test(
    'controller.background-coordinator.permission-host-destroyed.cancels-system-wait',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            call.method == 'isOverlayPermissionGranted' ? false : null,
      );
      final coordinator = BackgroundControlCoordinator(
        bridge: BackgroundControlBridge(transport),
        createSession: (_) => throw StateError('unexpected window'),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      await coordinator.requestEnable();
      await coordinator.confirmPermission();
      await coordinator.permissionHostDestroyed();
      expect(coordinator.state.phase, BackgroundControlPhase.off);
    },
  );

  test(
    'controller.background-coordinator.permission.late-check-does-not-block-next-attempt',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      final oldCheck = Completer<Object?>();
      var checks = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'isOverlayPermissionGranted') return null;
        checks++;
        if (checks == 3) return oldCheck.future;
        return false;
      });
      final coordinator = BackgroundControlCoordinator(
        bridge: BackgroundControlBridge(transport),
        createSession: (_) => throw StateError('unexpected window'),
        isLeaseCurrent: () => true,
        onState: (_) {},
      );
      addTearDown(coordinator.dispose);
      await coordinator.requestEnable();
      await coordinator.confirmPermission();
      final previousResume = coordinator.applicationResumed();
      await Future<void>.delayed(Duration.zero);
      await coordinator.close();
      await coordinator.requestEnable();
      await coordinator.confirmPermission();
      await coordinator.applicationResumed();
      oldCheck.complete(false);
      await previousResume;
      await Future<void>.delayed(Duration.zero);
      expect(checks, 6);
      expect(coordinator.state.phase, BackgroundControlPhase.off);
    },
  );

  test(
    'controller.background-coordinator.session.invalidation-failure-requires-recovery',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'failed'),
      );
      final coordinator = BackgroundControlCoordinator(
        bridge: BackgroundControlBridge(transport),
        createSession: (_) => throw StateError('no window expected'),
        isLeaseCurrent: () => false,
        onState: (_) {},
      );
      await coordinator.terminateSession(3);
      expect(coordinator.state.phase, BackgroundControlPhase.cleanupFailed);
    },
  );
}
