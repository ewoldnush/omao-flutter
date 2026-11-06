import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import '../models/controller_product.dart';
import '../widgets/controller_page_background.dart';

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
    super.key,
  }) : assert(products.length > 0, 'At least one product is required.');

  final List<ControllerProduct> products;
  final ControllerProductPageBuilder productPageBuilder;
  final ControllerConnectDevicePageBuilder connectDevicePageBuilder;
  final VoidCallback? onBack;
  final String title;
  final String backSemanticsIdentifier;

  @override
  ConsumerState<ControllerScreen> createState() => _ControllerScreenState();
}

class _ControllerScreenState extends ConsumerState<ControllerScreen> {
  late final PageController _pageController;
  late List<ControllerProduct> _products;
  late _ControllerPageIdentity _currentPage;
  var _currentPageIndex = 0;

  @override
  void initState() {
    super.initState();
    _products = _normalizeProducts(widget.products);
    _pageController = PageController();
    _currentPage = _ProductControllerPage(_products.first);
  }

  @override
  void didUpdateWidget(covariant ControllerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextProducts = _normalizeProducts(widget.products);
    if (listEquals(_products, nextProducts)) return;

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
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final tokens = AppearanceTokenCatalog.controller(appearanceMode);
    return AppearanceScope.controller(
      mode: appearanceMode,
      tokens: tokens,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
          systemStatusBarContrastEnforced: false,
        ),
        child: Scaffold(
          extendBodyBehindAppBar: true,
          body: Stack(
            children: [
              const ControllerPageBackground(),
              SafeArea(
                child: Column(
                  children: [
                    OmaoAppBar(
                      primary: false,
                      title: widget.title,
                      backStyle: OmaoBackStyle.white,
                      foregroundColor: Colors.white,
                      titleTextStyle: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                      ),
                      onBack:
                          widget.onBack ??
                          () => Navigator.of(context).maybePop(),
                      semanticsIdentifier: widget.backSemanticsIdentifier,
                    ),
                    Expanded(child: _buildPageView()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPageView() => Stack(
    children: [
      PageView.builder(
        key: const PageStorageKey('controller.products.page-view'),
        controller: _pageController,
        itemCount: _pageCount,
        onPageChanged: (pageIndex) {
          setState(() {
            _currentPageIndex = pageIndex;
            _currentPage = _pageIdentityAt(pageIndex);
          });
        },
        itemBuilder:
            (context, index) =>
                index == _products.length
                    ? _buildConnectDevicePage(context)
                    : _buildProductPage(context, _products[index]),
      ),
      if (_pageCount > 1)
        _ControllerProductPageIndicator(
          pageCount: _pageCount,
          currentPageIndex: _currentPageIndex,
        ),
    ],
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

  int get _pageCount => _products.length + 1;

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
  ) =>
      ControllerProduct.values.where(products.contains).toList(growable: false);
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
