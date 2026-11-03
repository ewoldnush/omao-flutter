import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_product_providers.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_entry_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/first_connection_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_screen.dart';

void main() {
  testWidgets('controller.entry.routes-history-products-to-unified-container', (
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
    expect(find.text('OMAO-ONE 内容'), findsOneWidget);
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
    expect(
      find.bySemanticsIdentifier('controller.products.page-indicator'),
      findsNothing,
    );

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
    expect(find.text('OMAO-ONE 内容'), findsOneWidget);
  });
}
