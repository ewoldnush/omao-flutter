import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/application/services/controller_entry_focus_policy.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/first_connection_screen.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_page_background.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_page_shell.dart';
import 'package:omao_app/shared/widgets/omao_app_bar.dart';

void main() {
  testWidgets('controller.screen.appends-connect-device-page', (tester) async {
    await _pumpScreen(tester, const [ControllerProduct.omaoMio]);

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);
    expect(_pageIndicator(tester, 0).properties.selected, isTrue);
    expect(_pageIndicator(tester, 1).properties.selected, isFalse);

    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('controller.page.connect-device')),
      findsOneWidget,
    );
    expect(find.text('新增设备内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
  });

  testWidgets('controller.screen.preserves-provided-product-order', (
    tester,
  ) async {
    await _pumpScreen(tester, const [
      ControllerProduct.omaoMio,
      ControllerProduct.omaoOne,
      ControllerProduct.omaoOne,
    ]);

    expect(find.byType(PageView), findsOneWidget);
    expect(
      find.byKey(const ValueKey('controller.product.omao_mio')),
      findsOneWidget,
    );
    expect(_pageIndicator(tester, 0).properties.selected, isTrue);

    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('controller.product.omao_one')),
      findsOneWidget,
    );
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);

    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('controller.page.connect-device')),
      findsOneWidget,
    );
    expect(_pageIndicator(tester, 2).properties.selected, isTrue);
  });

  testWidgets('controller.screen.initial-focus.opens-requested-product', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      const [ControllerProduct.omaoOne, ControllerProduct.omaoMio],
      initialFocus: const ControllerEntryFocus.product(
        ControllerProduct.omaoMio,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
  });

  testWidgets('controller.screen.initial-focus.opens-connect-device-page', (
    tester,
  ) async {
    await _pumpScreen(tester, const [
      ControllerProduct.omaoOne,
    ], initialFocus: const ControllerEntryFocus.connectDevice());
    await tester.pumpAndSettle();

    expect(find.text('新增设备内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
  });

  testWidgets('controller.screen.page-change-forwards-visible-product', (
    tester,
  ) async {
    final selectedProducts = <ControllerProduct>[];
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ControllerScreen(
            products: const [
              ControllerProduct.omaoOne,
              ControllerProduct.omaoMio,
            ],
            onProductPageSelected: selectedProducts.add,
            productPageBuilder: (_, _) => const SizedBox(),
            connectDevicePageBuilder: (_) => const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(selectedProducts, [ControllerProduct.omaoOne]);

    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(selectedProducts, [
      ControllerProduct.omaoOne,
      ControllerProduct.omaoMio,
    ]);
  });

  testWidgets('controller.screen.product-update-resets-invalid-active-page', (
    tester,
  ) async {
    await _pumpScreen(tester, const [
      ControllerProduct.omaoOne,
      ControllerProduct.omaoMio,
    ]);
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(find.text('OMAO-MIO 内容'), findsOneWidget);

    await _pumpScreen(tester, const [ControllerProduct.omaoOne]);
    await tester.pumpAndSettle();

    expect(find.text('OMAO-ONE 内容'), findsOneWidget);
    expect(find.text('OMAO-MIO 内容'), findsNothing);
    expect(_pageIndicator(tester, 0).properties.selected, isTrue);
    expect(_pageIndicator(tester, 1).properties.selected, isFalse);
  });

  testWidgets('controller.screen.product-update.preserves-current-product', (
    tester,
  ) async {
    await _pumpScreen(tester, const [ControllerProduct.omaoOne]);

    await _pumpScreen(tester, const [
      ControllerProduct.omaoOne,
      ControllerProduct.omaoMio,
    ]);
    await tester.pumpAndSettle();

    expect(find.text('OMAO-ONE 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 0).properties.selected, isTrue);
    expect(_pageIndicator(tester, 1).properties.selected, isFalse);
    expect(_pageIndicator(tester, 2).properties.selected, isFalse);
  });

  testWidgets('controller.screen.connect-page.focuses-new-product', (
    tester,
  ) async {
    await _pumpScreen(tester, const [ControllerProduct.omaoOne]);
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(find.text('新增设备内容'), findsOneWidget);

    await _pumpScreen(tester, const [
      ControllerProduct.omaoOne,
      ControllerProduct.omaoMio,
    ]);
    await tester.pumpAndSettle();

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
    expect(_pageIndicator(tester, 2).properties.selected, isFalse);
  });

  testWidgets('controller.screen.connect-page.known-product.stays', (
    tester,
  ) async {
    await _pumpScreen(tester, const [ControllerProduct.omaoOne]);
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    await _pumpScreen(tester, const [
      ControllerProduct.omaoOne,
      ControllerProduct.omaoOne,
    ]);
    await tester.pumpAndSettle();

    expect(find.text('新增设备内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
  });

  testWidgets('controller.screen.connection-success.focuses-known-product', (
    tester,
  ) async {
    await _pumpScreen(tester, const [
      ControllerProduct.omaoOne,
      ControllerProduct.omaoMio,
    ]);
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(find.text('新增设备内容'), findsOneWidget);

    await _pumpScreen(
      tester,
      const [ControllerProduct.omaoOne, ControllerProduct.omaoMio],
      productPageFocusIntent: const ControllerProductPageFocusIntent(
        product: OmaoProductId.omaoMio,
        successToken: 1,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);

    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(find.text('新增设备内容'), findsOneWidget);

    await _pumpScreen(
      tester,
      const [ControllerProduct.omaoOne, ControllerProduct.omaoMio],
      productPageFocusIntent: const ControllerProductPageFocusIntent(
        product: OmaoProductId.omaoMio,
        successToken: 1,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('新增设备内容'), findsOneWidget);
    expect(_pageIndicator(tester, 2).properties.selected, isTrue);
  });

  testWidgets('controller.screen.back.invokes-provided-intent', (tester) async {
    var backInvoked = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ControllerScreen(
            products: const [ControllerProduct.omaoOne],
            onBack: () => backInvoked = true,
            productPageBuilder: (_, _) => const SizedBox(),
            connectDevicePageBuilder: (_) => const SizedBox(),
          ),
        ),
      ),
    );

    await tester.tap(find.bySemanticsIdentifier('controller.screen.back'));

    expect(backInvoked, isTrue);
  });

  testWidgets('controller.screen.connect-page.reuses-fixed-shell', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ControllerScreen(
            products: const [ControllerProduct.omaoOne],
            productPageBuilder: (_, _) => const SizedBox(),
            connectDevicePageBuilder:
                (_) => const ControllerConnectDevicePage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ControllerPageShell), findsOneWidget);
    expect(find.byType(ControllerPageBackground), findsOneWidget);
    expect(find.byType(OmaoAppBar), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.screen.back'),
      findsOneWidget,
    );

    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsIdentifier('controller.content.connect-device'),
      findsOneWidget,
    );
    expect(find.byType(ControllerPageBackground), findsOneWidget);
    expect(find.byType(OmaoAppBar), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.screen.back'),
      findsOneWidget,
    );
  });
}

Future<void> _pumpScreen(
  WidgetTester tester,
  List<ControllerProduct> products, {
  ControllerEntryFocus? initialFocus,
  ControllerProductPageFocusIntent? productPageFocusIntent,
}) => tester.pumpWidget(
  ProviderScope(
    child: MaterialApp(
      home: ControllerScreen(
        products: products,
        initialFocus: initialFocus,
        productPageFocusIntent: productPageFocusIntent,
        productPageBuilder:
            (_, product) =>
                Center(child: Text('${product.pageConfiguration.title} 内容')),
        connectDevicePageBuilder: (_) => const Center(child: Text('新增设备内容')),
      ),
    ),
  ),
);

Semantics _pageIndicator(WidgetTester tester, int index) =>
    tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.identifier ==
                'controller.products.page-indicator.$index',
      ),
    );
