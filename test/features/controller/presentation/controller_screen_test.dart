import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_screen.dart';

void main() {
  testWidgets('controller.screen.renders-single-product-page', (tester) async {
    await _pumpScreen(tester, const [ControllerProduct.omaoMio]);

    expect(find.text('OMAO-MIO 内容'), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.products.page-indicator'),
      findsNothing,
    );
  });

  testWidgets('controller.screen.orders-and-pages-products', (tester) async {
    await _pumpScreen(tester, const [
      ControllerProduct.omaoMio,
      ControllerProduct.omaoOne,
      ControllerProduct.omaoOne,
    ]);

    expect(find.byType(PageView), findsOneWidget);
    expect(
      find.byKey(const ValueKey('controller.product.omao_one')),
      findsOneWidget,
    );
    expect(_pageIndicator(tester, 0).properties.selected, isTrue);

    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('controller.product.omao_mio')),
      findsOneWidget,
    );
    expect(_pageIndicator(tester, 1).properties.selected, isTrue);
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
    expect(
      find.bySemanticsIdentifier('controller.products.page-indicator'),
      findsNothing,
    );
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
          ),
        ),
      ),
    );

    await tester.tap(find.bySemanticsIdentifier('controller.screen.back'));

    expect(backInvoked, isTrue);
  });
}

Future<void> _pumpScreen(
  WidgetTester tester,
  List<ControllerProduct> products,
) => tester.pumpWidget(
  ProviderScope(
    child: MaterialApp(
      home: ControllerScreen(
        products: products,
        productPageBuilder:
            (_, product) =>
                Center(child: Text('${product.pageConfiguration.title} 内容')),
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
