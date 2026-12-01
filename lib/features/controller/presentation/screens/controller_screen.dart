import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/providers/controller_connection_flow.dart';
import '../../application/services/controller_entry_focus_policy.dart';
import '../models/controller_product.dart';
import '../widgets/controller_page_shell.dart';

typedef ControllerProductPageBuilder =
    Widget Function(BuildContext context, ControllerProduct product);
typedef ControllerConnectDevicePageBuilder =
    Widget Function(BuildContext context);

/// Presents one or more Controller product contents in their fixed UI order.
///
/// The complete Controller page and its product [PageView], followed by a
/// fixed page for connecting another device.
class ControllerScreen extends ConsumerStatefulWidget {
  const ControllerScreen({
    required this.products,
    required this.productPageBuilder,
    required this.connectDevicePageBuilder,
    this.onBack,
    this.title = '控制',
    this.backSemanticsIdentifier = 'controller.screen.back',
    this.onProductPageSelected,
    this.initialFocus,
    this.productPageFocusIntent,
    super.key,
  }) : assert(products.length > 0, 'At least one product is required.');

  final List<ControllerProduct> products;
  final ControllerProductPageBuilder productPageBuilder;
  final ControllerConnectDevicePageBuilder connectDevicePageBuilder;
  final VoidCallback? onBack;
  final String title;
  final String backSemanticsIdentifier;
  final ValueChanged<ControllerProduct>? onProductPageSelected;
  final ControllerEntryFocus? initialFocus;
  final ControllerProductPageFocusIntent? productPageFocusIntent;

  @override
  ConsumerState<ControllerScreen> createState() => _ControllerScreenState();
}

class _ControllerScreenState extends ConsumerState<ControllerScreen> {
  late final PageController _pageController;
  late List<ControllerProduct> _products;
  late _ControllerPageIdentity _currentPage;
  var _currentPageIndex = 0;
  var _lastConsumedProductPageSuccessToken = 0;

  @override
  void initState() {
    super.initState();
    _products = _normalizeProducts(widget.products);
    _currentPageIndex = _initialPageIndex();
    _pageController = PageController(initialPage: _currentPageIndex);
    _currentPage = _pageIdentityAt(_currentPageIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        if (_currentPageIndex < _products.length) {
          _notifyProductPageSelected(_products[_currentPageIndex]);
        }
        _consumeProductPageFocusIntent(widget.productPageFocusIntent);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ControllerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextProducts = _normalizeProducts(widget.products);
    if (listEquals(_products, nextProducts)) {
      _consumeProductPageFocusIntent(widget.productPageFocusIntent);
      return;
    }

    final previousProducts = _products;
    final nextPage = _resolveUpdatedPage(
      currentPage: _currentPage,
      previousProducts: previousProducts,
      nextProducts: nextProducts,
    );
    _products = nextProducts;
    final nextPageIndex = _pageIndexFor(nextPage);
    _currentPage = nextPage;
    _currentPageIndex = nextPageIndex;
    if (_pageController.hasClients &&
        _pageController.page?.round() != nextPageIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pageController.hasClients) {
          _pageController.jumpToPage(nextPageIndex);
        }
      });
    }
    _consumeProductPageFocusIntent(widget.productPageFocusIntent);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ControllerPageShell(
    title: widget.title,
    onBack: widget.onBack,
    backSemanticsIdentifier: widget.backSemanticsIdentifier,
    body: _buildPageView(),
    bodyOverlay:
        _pageCount > 1
            ? _ControllerProductPageIndicator(
              pageCount: _pageCount,
              currentPageIndex: _currentPageIndex,
            )
            : null,
  );

  Widget _buildPageView() => PageView.builder(
    key: const PageStorageKey('controller.products.page-view'),
    controller: _pageController,
    itemCount: _pageCount,
    onPageChanged: (pageIndex) {
      setState(() {
        _currentPageIndex = pageIndex;
        _currentPage = _pageIdentityAt(pageIndex);
      });
      if (pageIndex < _products.length) {
        _notifyProductPageSelected(_products[pageIndex]);
      }
    },
    itemBuilder:
        (context, index) =>
            index == _products.length
                ? _buildConnectDevicePage(context)
                : _buildProductPage(context, _products[index]),
  );

  Widget _buildProductPage(BuildContext context, ControllerProduct product) =>
      KeyedSubtree(
        key: ValueKey('controller.product.${product.productId.storageCode}'),
        child: widget.productPageBuilder(context, product),
      );

  Widget _buildConnectDevicePage(BuildContext context) => KeyedSubtree(
    key: const ValueKey('controller.page.connect-device'),
    child: widget.connectDevicePageBuilder(context),
  );

  void _notifyProductPageSelected(ControllerProduct product) =>
      widget.onProductPageSelected?.call(product);

  void _consumeProductPageFocusIntent(
    ControllerProductPageFocusIntent? intent,
  ) {
    if (intent == null ||
        intent.successToken <= _lastConsumedProductPageSuccessToken) {
      return;
    }
    final product = ControllerProduct.fromOmaoProductId(intent.product);
    final pageIndex = _products.indexOf(product);
    if (pageIndex < 0) return;
    _lastConsumedProductPageSuccessToken = intent.successToken;
    setState(() {
      _currentPage = _ProductControllerPage(product);
      _currentPageIndex = pageIndex;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pageController.hasClients) {
        _pageController.jumpToPage(pageIndex);
      }
    });
  }

  int get _pageCount => _products.length + 1;

  int _initialPageIndex() => switch (widget.initialFocus) {
    ControllerProductEntryFocus(:final product) => switch (_products.indexOf(
      product,
    )) {
      final index when index >= 0 => index,
      _ => _products.length,
    },
    ControllerConnectDeviceEntryFocus() => _products.length,
    null => 0,
  };

  _ControllerPageIdentity _pageIdentityAt(int pageIndex) =>
      pageIndex == _products.length
          ? const _ConnectDeviceControllerPage()
          : _ProductControllerPage(_products[pageIndex]);

  int _pageIndexFor(_ControllerPageIdentity page) => switch (page) {
    _ProductControllerPage(:final product) => _products.indexOf(product),
    _ConnectDeviceControllerPage() => _products.length,
  };

  static _ControllerPageIdentity _resolveUpdatedPage({
    required _ControllerPageIdentity currentPage,
    required List<ControllerProduct> previousProducts,
    required List<ControllerProduct> nextProducts,
  }) => switch (currentPage) {
    _ProductControllerPage(:final product)
        when nextProducts.contains(product) =>
      _ProductControllerPage(product),
    _ProductControllerPage() => _ProductControllerPage(nextProducts.first),
    _ConnectDeviceControllerPage() => switch (nextProducts
        .where((product) => !previousProducts.contains(product))
        .toList()) {
      [final addedProduct, ...] => _ProductControllerPage(addedProduct),
      [] => const _ConnectDeviceControllerPage(),
    },
  };

  static List<ControllerProduct> _normalizeProducts(
    List<ControllerProduct> products,
  ) => List<ControllerProduct>.unmodifiable({
    for (final product in products) product,
  });
}

sealed class _ControllerPageIdentity {
  const _ControllerPageIdentity();
}

class _ProductControllerPage extends _ControllerPageIdentity {
  const _ProductControllerPage(this.product);

  final ControllerProduct product;
}

class _ConnectDeviceControllerPage extends _ControllerPageIdentity {
  const _ConnectDeviceControllerPage();
}

class _ControllerProductPageIndicator extends StatelessWidget {
  const _ControllerProductPageIndicator({
    required this.pageCount,
    required this.currentPageIndex,
  });

  final int pageCount;
  final int currentPageIndex;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    bottom: 12,
    child: Semantics(
      container: true,
      label: '产品页面指示器',
      identifier: 'controller.products.page-indicator',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(
          pageCount,
          (index) => Semantics(
            selected: index == currentPageIndex,
            label: '第${index + 1}页',
            identifier: 'controller.products.page-indicator.$index',
            child: Container(
              width: index == currentPageIndex ? 18 : 7,
              height: 4,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color:
                    index == currentPageIndex ? Colors.white : Colors.white54,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
