import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/application/providers/controller_product_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/controller_entry_focus_policy.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_entry_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/first_connection_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_screen.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  testWidgets(
    'controller.connect-device.history-hint.visible-in-both-entries',
    (tester) async {
      tester.view.physicalSize = const Size(390, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<void> showEntry(List<ControllerProduct> history) async {
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(history.length),
            overrides: [
              connectedControllerProductsProvider.overrideWith(
                (ref) async => history,
              ),
              controllerProductPageBuilderProvider.overrideWithValue(
                (_, product) => Text(product.name),
              ),
            ],
            child: const MaterialApp(home: ControllerEntryScreen()),
          ),
        );
        await tester.pumpAndSettle();
      }

      const hint = '如果曾经连接过，可以右滑编辑配置哦～';
      await showEntry(const []);
      expect(find.byType(FirstConnectionScreen), findsOneWidget);
      expect(find.text(hint), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.first-connection.start'),
        findsOneWidget,
      );

      await showEntry(const [ControllerProduct.omaoOne]);
      expect(find.byType(ControllerScreen), findsOneWidget);
      expect(find.text(hint), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.first-connection.start'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('controller.entry.history-without-runtime-opens-connect-device', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => const [
              ControllerProduct.omaoMio,
              ControllerProduct.omaoOne,
            ],
          ),
          controllerProductPageBuilderProvider.overrideWithValue(
            (_, product) =>
                Center(child: Text('${product.pageConfiguration.title} 内容')),
          ),
        ],
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ControllerScreen), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);
    expect(
      find.byKey(const ValueKey('controller.page.connect-device')),
      findsOneWidget,
    );
    expect(_pageIndicator(tester, 2).properties.selected, isTrue);
  });

  testWidgets('controller.entry.history-empty.shows-first-connection', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => const [],
          ),
        ],
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(FirstConnectionScreen), findsOneWidget);
    expect(find.byType(ControllerScreen), findsNothing);
  });

  testWidgets('controller.entry.connect-page.injects-builder', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => const [ControllerProduct.omaoOne],
          ),
          controllerProductPageBuilderProvider.overrideWithValue(
            (_, product) =>
                Center(child: Text('${product.pageConfiguration.title} 内容')),
          ),
          controllerConnectDevicePageBuilderProvider.overrideWithValue(
            (_) => const Center(child: Text('入口新增设备内容')),
          ),
        ],
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(find.text('入口新增设备内容'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('controller.page.connect-device')),
      findsOneWidget,
    );
  });

  testWidgets('controller.entry.external-focus.prefers-active-strength', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => const [
              ControllerProduct.omaoOne,
              ControllerProduct.omaoMio,
            ],
          ),
          controllerProductEntryFactsProvider.overrideWith((ref, product) {
            return ControllerProductEntryFacts(
              hasActiveStrengthOutput: product == ControllerProduct.omaoMio,
              isConnected: true,
            );
          }),
          controllerProductPageBuilderProvider.overrideWithValue(
            (_, product) =>
                Center(child: Text('${product.pageConfiguration.title} 内容')),
          ),
        ],
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
  });

  testWidgets('controller.entry.external-focus.falls-back-to-connect-device', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => const [ControllerProduct.omaoOne],
          ),
          controllerProductEntryFactsProvider.overrideWith(
            (ref, product) => const ControllerProductEntryFacts(
              hasActiveStrengthOutput: false,
              isConnected: false,
            ),
          ),
          controllerConnectDevicePageBuilderProvider.overrideWithValue(
            (_) => const Center(child: Text('入口默认新增设备内容')),
          ),
        ],
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('入口默认新增设备内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
  });

  testWidgets('controller.entry.external-focus.uses-active-mio-runtime', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => const [
              ControllerProduct.omaoMio,
              ControllerProduct.omaoOne,
            ],
          ),
          deviceConnectionRuntimeCatalogProvider.overrideWithValue(
            _FakeRuntimeCatalog([
              _readyRuntime(OmaoProductId.omaoOne, logicalDeviceId: 'one'),
              _readyRuntime(OmaoProductId.omaoMio, logicalDeviceId: 'mio'),
            ]),
          ),
          controllerPresetControlStateProvider.overrideWith(
            (ref, product) =>
                product == OmaoProductId.omaoMio
                    ? _grantedPresetState(logicalDeviceId: 'mio')
                    : const PresetControlState(),
          ),
          mioControllerStateNotifierProvider.overrideWith(
            _PositiveMioControllerStateNotifier.new,
          ),
          controllerProductPageBuilderProvider.overrideWithValue(
            (_, product) =>
                Center(child: Text('${product.pageConfiguration.title} 内容')),
          ),
        ],
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
  });

  testWidgets('controller.entry.external-focus.uses-first-ready-runtime', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => const [
              ControllerProduct.omaoMio,
              ControllerProduct.omaoOne,
            ],
          ),
          deviceConnectionRuntimeCatalogProvider.overrideWithValue(
            _FakeRuntimeCatalog([
              _readyRuntime(OmaoProductId.omaoOne, logicalDeviceId: 'one'),
              _readyRuntime(OmaoProductId.omaoMio, logicalDeviceId: 'mio'),
            ]),
          ),
          controllerPresetControlStateProvider.overrideWith(
            (ref, product) => const PresetControlState(),
          ),
          controllerProductPageBuilderProvider.overrideWithValue(
            (_, product) =>
                Center(child: Text('${product.pageConfiguration.title} 内容')),
          ),
        ],
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('OMAO-ONE 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 0).properties.selected, isTrue);
  });

  testWidgets('controller.entry.history-load-failure.keeps-loading-state', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => throw StateError('history unavailable'),
          ),
        ],
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(FirstConnectionScreen), findsNothing);
    expect(find.byType(ControllerScreen), findsNothing);
  });

  testWidgets('controller.entry.history-change.updates-product-pages', (
    tester,
  ) async {
    final productsProvider = StateProvider<List<ControllerProduct>>(
      (ref) => const [ControllerProduct.omaoOne],
    );
    final container = ProviderContainer(
      overrides: [
        connectedControllerProductsProvider.overrideWith(
          (ref) async => ref.watch(productsProvider),
        ),
        controllerProductPageBuilderProvider.overrideWithValue(
          (_, product) =>
              Center(child: Text('${product.pageConfiguration.title} 内容')),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(_pageIndicator(tester, 0).properties.selected, isFalse);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);

    container.read(productsProvider.notifier).state = const [
      ControllerProduct.omaoMio,
      ControllerProduct.omaoOne,
    ];
    await tester.pumpAndSettle();

    expect(find.byType(ControllerScreen), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.products.page-indicator'),
      findsOneWidget,
    );
    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 0).properties.selected, isFalse);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
    expect(_pageIndicator(tester, 2).properties.selected, isFalse);
  });

  testWidgets('controller.entry.history-change.focuses-new-product', (
    tester,
  ) async {
    final productsProvider = StateProvider<List<ControllerProduct>>(
      (ref) => const [ControllerProduct.omaoOne],
    );
    final container = ProviderContainer(
      overrides: [
        connectedControllerProductsProvider.overrideWith(
          (ref) async => ref.watch(productsProvider),
        ),
        controllerProductPageBuilderProvider.overrideWithValue(
          (_, product) =>
              Center(child: Text('${product.pageConfiguration.title} 内容')),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsIdentifier('controller.content.connect-device'),
      findsOneWidget,
    );

    container.read(productsProvider.notifier).state = const [
      ControllerProduct.omaoOne,
      ControllerProduct.omaoMio,
    ];
    await tester.pumpAndSettle();

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
    expect(_pageIndicator(tester, 2).properties.selected, isFalse);
  });

  testWidgets('controller.entry.connection-success.waits-for-product-history', (
    tester,
  ) async {
    final productsProvider = StateProvider<List<ControllerProduct>>(
      (ref) => const [ControllerProduct.omaoOne],
    );
    final container = ProviderContainer(
      overrides: [
        connectedControllerProductsProvider.overrideWith(
          (ref) async => ref.watch(productsProvider),
        ),
        controllerConnectionFlowProvider.overrideWith(_MioFocusIntentFlow.new),
        controllerProductPageBuilderProvider.overrideWithValue(
          (_, product) =>
              Center(child: Text('${product.pageConfiguration.title} 内容')),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('controller.page.connect-device')),
      findsOneWidget,
    );
    expect(find.text('OMAO-MIO 内容'), findsNothing);

    container.read(productsProvider.notifier).state = const [
      ControllerProduct.omaoOne,
      ControllerProduct.omaoMio,
    ];
    await tester.pumpAndSettle();

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
    expect(
      container.read(controllerConnectionFlowProvider).productPageFocusIntent,
      isNull,
    );
  });

  testWidgets(
    'controller.entry.connection-success.focuses-known-product-immediately',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          connectedControllerProductsProvider.overrideWith(
            (ref) async => const [
              ControllerProduct.omaoOne,
              ControllerProduct.omaoMio,
            ],
          ),
          controllerConnectionFlowProvider.overrideWith(
            _MioFocusIntentFlow.new,
          ),
          controllerProductPageBuilderProvider.overrideWithValue(
            (_, product) =>
                Center(child: Text('${product.pageConfiguration.title} 内容')),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ControllerEntryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('OMAO-MIO 内容'), findsOneWidget);
      expect(_pageIndicator(tester, 1).properties.selected, isTrue);
      expect(
        container.read(controllerConnectionFlowProvider).productPageFocusIntent,
        isNull,
      );
    },
  );

  testWidgets('controller.entry.storage-epoch.hides-previous-products', (
    tester,
  ) async {
    final nextEpochProducts = Completer<List<ControllerProduct>>();
    final container = ProviderContainer(
      overrides: [
        connectedControllerProductsProvider.overrideWith((ref) async {
          final storageEpoch = ref.watch(userStorageEpochProvider);
          if (storageEpoch == 0) return const [ControllerProduct.omaoOne];
          return nextEpochProducts.future;
        }),
        controllerProductPageBuilderProvider.overrideWithValue(
          (_, product) =>
              Center(child: Text('${product.pageConfiguration.title} 内容')),
        ),
      ],
    );
    addTearDown(() {
      if (!nextEpochProducts.isCompleted) nextEpochProducts.complete(const []);
      container.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ControllerEntryScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ControllerScreen), findsOneWidget);

    container.read(userStorageEpochProvider.notifier).state = 1;
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(ControllerScreen), findsNothing);
    expect(find.text('OMAO-ONE 内容'), findsNothing);
  });
}

Semantics _pageIndicator(WidgetTester tester, int index) =>
    tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.identifier ==
                'controller.products.page-indicator.$index',
      ),
    );

class _MioFocusIntentFlow extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() => const ControllerConnectionFlowState(
    productPageFocusIntent: ControllerProductPageFocusIntent(
      product: OmaoProductId.omaoMio,
      successToken: 1,
    ),
  );
}

DeviceRuntimeSnapshot _readyRuntime(
  OmaoProductId product, {
  required String logicalDeviceId,
}) => DeviceRuntimeSnapshot(
  logicalDeviceId: logicalDeviceId,
  connectionSessionId: 1,
  connectionState: DeviceConnectionState.ready,
  displayName: logicalDeviceId,
  isOutputAvailable: true,
  product: product,
);

PresetControlState _grantedPresetState({required String logicalDeviceId}) =>
    PresetControlState(
      target: DeviceSignalControlTarget(
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: 1,
      ),
      status: PresetControlStatus.granted,
      grantId: DeviceOutputGrantId(),
    );

class _PositiveMioControllerStateNotifier extends MioControllerStateNotifier {
  @override
  MioControllerUiState build() => const MioControllerUiState(intensity: 66);
}

class _FakeRuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  const _FakeRuntimeCatalog(this.devices);

  @override
  final List<DeviceRuntimeSnapshot> devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices => devices
      .where(
        (device) =>
            device.connectionState == DeviceConnectionState.ready &&
            device.isOutputAvailable,
      )
      .toList(growable: false);

  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) {
    final runtime = deviceOf(logicalDeviceId);
    return runtime == null
        ? const DeviceConnectionUnavailable(
          reason: DeviceConnectionUnavailableReason.unknown,
          connectionSessionId: null,
        )
        : DeviceConnectionAvailable(runtime);
  }

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) {
    for (final runtime in devices) {
      if (runtime.logicalDeviceId == logicalDeviceId) return runtime;
    }
    return null;
  }
}
