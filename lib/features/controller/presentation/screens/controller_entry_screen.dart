import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/storage/user_storage_service.dart';
import '../../application/providers/controller_product_providers.dart';
import '../../application/providers/controller_connection_flow.dart';
import '../../application/services/controller_entry_focus_policy.dart';
import '../models/controller_product.dart';
import 'controller_product_page.dart';
import 'controller_screen.dart';
import 'first_connection_screen.dart';

/// Builds the stateful product contents used by the controller entry.
///
/// Kept as a presentation override point so entry routing can be verified
/// without bootstrapping the ONE waveform services.
final controllerProductPageBuilderProvider =
    Provider<ControllerProductPageBuilder>((ref) {
      return (_, product) => switch (product) {
        ControllerProduct.omaoOne => const ControllerProductPage(),
        ControllerProduct.omaoMio => const ControllerProductPage(
          product: ControllerProduct.omaoMio,
        ),
      };
    });

/// Builds the reusable final page for adding another Controller product.
///
/// Keeping this at the entry boundary makes the complete page composition
/// explicit and lets widget tests replace only this content when needed.
final controllerConnectDevicePageBuilderProvider =
    Provider<ControllerConnectDevicePageBuilder>((ref) {
      return (_) => const ControllerConnectDevicePage();
    });

class ControllerEntryScreen extends ConsumerStatefulWidget {
  const ControllerEntryScreen({super.key});

  @override
  ConsumerState<ControllerEntryScreen> createState() =>
      _ControllerEntryScreenState();
}

class _ControllerEntryScreenState extends ConsumerState<ControllerEntryScreen> {
  _ControllerProductsSnapshot? _lastSuccessfulProducts;

  @override
  Widget build(BuildContext context) {
    final productsAsync = ref.watch(connectedControllerProductsProvider);
    final focusIntent = ref.watch(
      controllerConnectionFlowProvider.select(
        (state) => state.productPageFocusIntent,
      ),
    );
    final storageEpoch = ref.watch(userStorageEpochProvider);

    return productsAsync.when(
      data: (products) {
        final orderedProducts = ref.watch(
          controllerProductPresentationOrderProvider,
        );
        _lastSuccessfulProducts = _ControllerProductsSnapshot(
          storageEpoch: storageEpoch,
          products: orderedProducts,
        );
        return _buildProductsPage(orderedProducts, storageEpoch, focusIntent);
      },
      loading: () {
        final lastSuccessfulProducts = _lastSuccessfulProducts;
        if (lastSuccessfulProducts?.storageEpoch == storageEpoch) {
          return _buildProductsPage(
            lastSuccessfulProducts!.products,
            storageEpoch,
            focusIntent,
          );
        }
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      },
      error:
          (_, __) =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
    );
  }

  Widget _buildProductsPage(
    List<ControllerProduct> products,
    int storageEpoch,
    ControllerProductPageFocusIntent? focusIntent,
  ) {
    if (products.isEmpty) return const FirstConnectionScreen();
    final factsByProduct = {
      for (final product in products)
        product: ref.watch(controllerProductEntryFactsProvider(product)),
    };
    final initialFocus = const ControllerEntryFocusPolicy().resolve(
      orderedProducts: products,
      factsByProduct: factsByProduct,
    );
    final eligibleFocusIntent =
        focusIntent != null &&
                products.contains(
                  ControllerProduct.fromOmaoProductId(focusIntent.product),
                )
            ? focusIntent
            : null;
    if (eligibleFocusIntent != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(controllerConnectionFlowProvider.notifier)
            .consumeProductPageFocusIntent(eligibleFocusIntent.successToken);
      });
    }
    return ControllerScreen(
      key: ValueKey('controller.screen.storage-epoch.$storageEpoch'),
      products: products,
      initialFocus: initialFocus,
      productPageFocusIntent: eligibleFocusIntent,
      productPageBuilder: ref.watch(controllerProductPageBuilderProvider),
      connectDevicePageBuilder: ref.watch(
        controllerConnectDevicePageBuilderProvider,
      ),
    );
  }
}

class _ControllerProductsSnapshot {
  const _ControllerProductsSnapshot({
    required this.storageEpoch,
    required this.products,
  });

  final int storageEpoch;
  final List<ControllerProduct> products;
}
