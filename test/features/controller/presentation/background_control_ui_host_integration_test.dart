import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/background_control_coordinator_provider.dart';
import 'package:omao_app/features/controller/application/providers/background_control_products_provider.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/presentation/widgets/background_control_ui_host.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_background_control_card.dart';
import 'package:omao_app/features/controller/presentation/models/background_control_card_view_model.dart';

void main() {
  testWidgets(
    'controller.background-window.output-recovery.syncs-while-paused',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.omao/background_control');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final syncedAvailability = <bool>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'isOverlayPermissionGranted':
          case 'showFloatingWindow':
            return true;
          case 'syncFloatingUi':
            final args = call.arguments as Map;
            final products = args['products'] as List;
            syncedAvailability.add(
              (products.single as Map)['canControl'] as bool,
            );
            return true;
          case 'moveAppToBackground':
            final args = Map<String, Object?>.from(call.arguments as Map)
              ..['visibility'] = 'background';
            await messenger.handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(
                MethodCall('onFloatingHostVisibilityChanged', args),
              ),
              (_) {},
            );
            return null;
          case 'hideFloatingWindow':
          case 'invalidateSession':
            return null;
        }
        return null;
      });
      BackgroundControlProduct product(bool available) =>
          BackgroundControlProduct(
            productId: OmaoProductId.omaoMio,
            displayName: 'MIO',
            connectionStatus: DeviceConnectionStatus.connected,
            logicalDeviceId: 'mio',
            connectionSessionId: 1,
            canControl: available,
            disabledReason:
                available
                    ? null
                    : BackgroundControlDisabledReason.targetUnavailable,
            channels: const [],
          );
      final products = StateProvider<List<BackgroundControlProduct>>(
        (_) => [product(true)],
      );
      final domainEvents = StreamController<Object?>.broadcast(sync: true);
      addTearDown(domainEvents.close);
      final lifecycle = SessionLifecycle()..beginSession('user');
      addTearDown(lifecycle.dispose);
      final container = ProviderContainer(
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          backgroundControlProductsProvider.overrideWith(
            (ref) => ref.watch(products),
          ),
          backgroundControlDomainWatchProvider.overrideWith(
            (ref) => (_, __) => domainEvents.stream,
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SizedBox(),
        ),
      );
      final owner = container.read(
        backgroundControlCoordinatorProvider.notifier,
      );
      await owner.requestEnable(OmaoProductId.omaoMio);
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.on,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      addTearDown(() {
        final binding = tester.binding;
        if (binding.lifecycleState == AppLifecycleState.paused) {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        }
        if (binding.lifecycleState == AppLifecycleState.hidden) {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        }
        if (binding.lifecycleState == AppLifecycleState.inactive) {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
      });

      container.read(products.notifier).state = [product(false)];
      domainEvents.add(null);
      await tester.idle();
      expect(syncedAvailability.last, isFalse);

      container.read(products.notifier).state = [product(true)];
      domainEvents.add(null);
      await tester.idle();
      expect(syncedAvailability.last, isTrue);
      final count = syncedAvailability.length;
      await owner.close();
      domainEvents.add(null);
      await tester.idle();
      expect(syncedAvailability, hasLength(count));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('controller.background-window.navigation.retains-global-owner', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('com.omao/background_control');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var granted = false;
    var shows = 0;
    var hides = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted':
          return granted;
        case 'showFloatingWindow':
          shows++;
          return true;
        case 'syncFloatingUi':
          return true;
        case 'hideFloatingWindow':
          hides++;
          return null;
        case 'moveAppToBackground':
          final args = Map<String, Object?>.from(call.arguments as Map)
            ..['visibility'] = 'background';
          await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              MethodCall('onFloatingHostVisibilityChanged', args),
            ),
            (_) {},
          );
          return null;
      }
      return null;
    });
    final lifecycle = SessionLifecycle()..beginSession('user');
    addTearDown(lifecycle.dispose);
    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        backgroundControlProductsProvider.overrideWithValue([
          BackgroundControlProduct(
            productId: OmaoProductId.omaoMio,
            displayName: 'MIO',
            connectionStatus: DeviceConnectionStatus.connected,
            canControl: true,
            logicalDeviceId: 'mio',
            connectionSessionId: 1,
            channels: [],
          ),
        ]),
      ],
    );
    addTearDown(container.dispose);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: BackgroundControlUiHost(
          navigatorKey: key,
          child: MaterialApp(
            navigatorKey: key,
            home: const Scaffold(body: Text('控制页')),
          ),
        ),
      ),
    );
    final owner = container.read(backgroundControlCoordinatorProvider.notifier);
    await owner.requestEnable(OmaoProductId.omaoMio);
    await tester.pumpAndSettle();
    expect(find.text('开启悬浮框权限'), findsOneWidget);
    unawaited(
      key.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('另一页')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(backgroundControlCoordinatorProvider).phase,
      BackgroundControlPhase.awaitingPermissionConfirmation,
    );
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('开启悬浮框权限'), findsOneWidget);
    await owner.close();
    await tester.pumpAndSettle();
    granted = true;
    final enabling = owner.requestEnable(OmaoProductId.omaoMio);
    await tester.pump();
    await enabling;
    expect(
      container.read(backgroundControlCoordinatorProvider).phase,
      BackgroundControlPhase.on,
    );
    unawaited(
      key.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('另一页')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('控制页'), findsOneWidget);
    expect(
      container.read(backgroundControlCoordinatorProvider).phase,
      BackgroundControlPhase.on,
    );
    expect(shows, 1);
    expect(hides, 0);
    await owner.close();
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'controller.background-window.activation.connects-entry-and-permission',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.omao/background_control');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var granted = false;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'isOverlayPermissionGranted':
            return granted;
          case 'showFloatingWindow':
          case 'syncFloatingUi':
            return true;
          case 'moveAppToBackground':
            final args = Map<String, Object?>.from(call.arguments as Map)
              ..['visibility'] = 'background';
            await messenger.handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(
                MethodCall('onFloatingHostVisibilityChanged', args),
              ),
              (_) {},
            );
            return null;
        }
        return null;
      });
      final lifecycle = SessionLifecycle()..beginSession('user');
      addTearDown(lifecycle.dispose);
      final products = [
        for (final id in OmaoProductId.values)
          BackgroundControlProduct(
            productId: id,
            displayName: id.name,
            connectionStatus: DeviceConnectionStatus.connected,
            canControl: true,
            logicalDeviceId: id.name,
            connectionSessionId: 1,
            channels: [],
          ),
      ];
      final container = ProviderContainer(
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          backgroundControlProductsProvider.overrideWithValue(products),
        ],
      );
      addTearDown(container.dispose);
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: BackgroundControlUiHost(
            navigatorKey: key,
            child: MaterialApp(
              navigatorKey: key,
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, child) {
                    final phase =
                        ref.watch(backgroundControlCoordinatorProvider).phase;
                    return Column(
                      children: [
                        for (final product in products)
                          ControllerBackgroundControlCard(
                            model: BackgroundControlCardViewModel.fromState(
                              cardId:
                                  product.productId == OmaoProductId.omaoOne
                                      ? 'one'
                                      : 'mio',
                              isConnected: true,
                              phase: phase,
                              product: product,
                            ),
                            onHelpTap: () {},
                            onUnavailableTap: () {},
                            onSwitchTap: () {
                              final owner = ref.read(
                                backgroundControlCoordinatorProvider.notifier,
                              );
                              unawaited(
                                phase == BackgroundControlPhase.on
                                    ? owner.close()
                                    : owner.requestEnable(product.productId),
                              );
                            },
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(
        find.bySemanticsIdentifier('controller.background-control.one.toggle'),
      );
      await tester.pumpAndSettle();
      expect(find.text('开启悬浮框权限'), findsOneWidget);
      await tester.tap(find.text('去系统设置'));
      await tester.pumpAndSettle();
      expect(
        calls.where((c) => c.method == 'openOverlayPermissionSettings'),
        hasLength(1),
      );
      granted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('悬浮控制已开启'), findsNWidgets(2));
      final methods =
          calls
              .map((c) => c.method)
              .where(
                (name) => [
                  'showFloatingWindow',
                  'syncFloatingUi',
                  'moveAppToBackground',
                ].contains(name),
              )
              .toList();
      expect(methods.take(3), [
        'showFloatingWindow',
        'syncFloatingUi',
        'moveAppToBackground',
      ]);
      final snapshots =
          calls
              .where(
                (c) => [
                  'showFloatingWindow',
                  'syncFloatingUi',
                  'moveAppToBackground',
                ].contains(c.method),
              )
              .map((c) => c.arguments as Map)
              .toList();
      expect(
        snapshots
            .map((a) => (a['sessionGeneration'], a['activationGeneration']))
            .toSet(),
        hasLength(1),
      );
      await tester.tap(
        find.bySemanticsIdentifier('controller.background-control.one.toggle'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('controller.background-control.mio.toggle'),
      );
      await tester.pumpAndSettle();
      expect(find.text('悬浮控制已开启'), findsNWidgets(2));
      await container
          .read(backgroundControlCoordinatorProvider.notifier)
          .close();
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'controller.background-window.lifecycle.closes-on-actual-foreground',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.omao/background_control');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var hides = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'isOverlayPermissionGranted':
          case 'showFloatingWindow':
          case 'syncFloatingUi':
            return true;
          case 'moveAppToBackground':
            final args = Map<String, Object?>.from(call.arguments as Map)
              ..['visibility'] = 'background';
            await messenger.handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(
                MethodCall('onFloatingHostVisibilityChanged', args),
              ),
              (_) {},
            );
            return null;
          case 'hideFloatingWindow':
            hides++;
            return null;
        }
        return null;
      });
      final lifecycle = SessionLifecycle()..beginSession('user');
      addTearDown(lifecycle.dispose);
      final container = ProviderContainer(
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          backgroundControlProductsProvider.overrideWithValue([
            BackgroundControlProduct(
              productId: OmaoProductId.omaoMio,
              displayName: 'MIO',
              connectionStatus: DeviceConnectionStatus.connected,
              canControl: true,
              logicalDeviceId: 'mio',
              connectionSessionId: 1,
              channels: [],
            ),
          ]),
        ],
      );
      addTearDown(container.dispose);
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: BackgroundControlUiHost(
            navigatorKey: key,
            child: MaterialApp(navigatorKey: key, home: const Scaffold()),
          ),
        ),
      );
      final owner = container.read(
        backgroundControlCoordinatorProvider.notifier,
      );
      final first = owner.requestEnable(OmaoProductId.omaoMio);
      await tester.pump();
      await first;
      final old = owner.permissionToken!;
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.on,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.off,
      );
      expect(hides, 1);
      final second = owner.requestEnable(OmaoProductId.omaoMio);
      await tester.pump();
      await second;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('onFloatingHostVisibilityChanged', {
            'sessionGeneration': old.$1,
            'activationGeneration': old.$2,
            'visibility': 'foreground',
          }),
        ),
        (_) {},
      );
      await tester.pump();
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.on,
      );
      expect(hides, 1);
      await owner.close();
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('controller.background-host.invalidation.shows-current-failure', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('com.omao/background_control');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isOverlayPermissionGranted':
        case 'showFloatingWindow':
        case 'syncFloatingUi':
          return true;
        case 'moveAppToBackground':
          final args = Map<String, Object?>.from(call.arguments as Map);
          args['visibility'] = 'background';
          await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              MethodCall('onFloatingHostVisibilityChanged', args),
            ),
            (_) {},
          );
          return null;
      }
      return null;
    });
    final lifecycle = SessionLifecycle()..beginSession('user');
    addTearDown(lifecycle.dispose);
    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        backgroundControlProductsProvider.overrideWithValue([
          BackgroundControlProduct(
            productId: OmaoProductId.omaoMio,
            displayName: 'MIO',
            connectionStatus: DeviceConnectionStatus.connected,
            canControl: true,
            logicalDeviceId: 'mio',
            connectionSessionId: 1,
            channels: [],
          ),
        ]),
      ],
    );
    addTearDown(container.dispose);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: BackgroundControlUiHost(
          navigatorKey: key,
          child: MaterialApp(
            navigatorKey: key,
            home: const Scaffold(body: Text('主页')),
          ),
        ),
      ),
    );
    final owner = container.read(backgroundControlCoordinatorProvider.notifier);
    final enabling = owner.requestEnable(OmaoProductId.omaoMio);
    await tester.pump();
    await enabling;
    expect(
      container.read(backgroundControlCoordinatorProvider).phase,
      BackgroundControlPhase.on,
    );
    final token = owner.permissionToken!;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('onFloatingWindowInvalidated', {
          'sessionGeneration': token.$1,
          'activationGeneration': token.$2,
          'reason': 'permissionRevoked',
        }),
      ),
      (_) {},
    );
    await tester.pump();
    await tester.pump();
    expect(
      container.read(backgroundControlCoordinatorProvider).phase,
      BackgroundControlPhase.off,
    );
    expect(find.text('悬浮窗权限已关闭'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });
}
