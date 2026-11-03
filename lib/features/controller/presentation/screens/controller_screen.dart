import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import '../models/controller_product.dart';
import '../widgets/controller_page_background.dart';

typedef ControllerProductPageBuilder =
    Widget Function(BuildContext context, ControllerProduct product);

/// Presents one or more Controller product contents in their fixed UI order.
///
/// The complete Controller page and its product [PageView].
class ControllerScreen extends ConsumerStatefulWidget {
  const ControllerScreen({
    required this.products,
    required this.productPageBuilder,
    this.onBack,
    this.title = '控制',
    this.backSemanticsIdentifier = 'controller.screen.back',
    super.key,
  }) : assert(products.length > 0, 'At least one product is required.');

  final List<ControllerProduct> products;
  final ControllerProductPageBuilder productPageBuilder;
  final VoidCallback? onBack;
  final String title;
  final String backSemanticsIdentifier;

  @override
  ConsumerState<ControllerScreen> createState() => _ControllerScreenState();
}

class _ControllerScreenState extends ConsumerState<ControllerScreen> {
  late final PageController _pageController;
  late List<ControllerProduct> _products;
  var _currentPageIndex = 0;

  @override
  void initState() {
    super.initState();
    _products = _normalizeProducts(widget.products);
    _pageController = PageController();
  }

  @override
  void didUpdateWidget(covariant ControllerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextProducts = _normalizeProducts(widget.products);
    if (listEquals(_products, nextProducts)) return;

    _products = nextProducts;
    if (_currentPageIndex >= _products.length) {
      _currentPageIndex = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pageController.hasClients) _pageController.jumpToPage(0);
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
                        widget.onBack ?? () => Navigator.of(context).maybePop(),
                    semanticsIdentifier: widget.backSemanticsIdentifier,
                  ),
                  Expanded(child: _buildPageView()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPageView() => Stack(
    children: [
      PageView.builder(
        key: const PageStorageKey('controller.products.page-view'),
        controller: _pageController,
        itemCount: _products.length,
        onPageChanged: (pageIndex) {
          setState(() {
            _currentPageIndex = pageIndex;
          });
        },
        itemBuilder:
            (context, index) => _buildProductPage(context, _products[index]),
      ),
      if (_products.length > 1)
        _ControllerProductPageIndicator(
          productCount: _products.length,
          currentPageIndex: _currentPageIndex,
        ),
    ],
  );

  Widget _buildProductPage(BuildContext context, ControllerProduct product) =>
      KeyedSubtree(
        key: ValueKey('controller.product.${product.productId.storageCode}'),
        child: widget.productPageBuilder(context, product),
      );

  static List<ControllerProduct> _normalizeProducts(
    List<ControllerProduct> products,
  ) =>
      ControllerProduct.values.where(products.contains).toList(growable: false);
}

class _ControllerProductPageIndicator extends StatelessWidget {
  const _ControllerProductPageIndicator({
    required this.productCount,
    required this.currentPageIndex,
  });

  final int productCount;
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
          productCount,
          (index) => Semantics(
            selected: index == currentPageIndex,
            label: '第${index + 1}个产品页',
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
