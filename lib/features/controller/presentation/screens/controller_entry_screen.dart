import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/providers/controller_product_providers.dart';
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

class ControllerEntryScreen extends ConsumerWidget {
  const ControllerEntryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final productsAsync = ref.watch(connectedControllerProductsProvider);

    return productsAsync.when(
      data: (products) {
        if (products.isEmpty) {
          return const FirstConnectionScreen();
        }
        return ControllerScreen(
          products: products,
          productPageBuilder: ref.watch(controllerProductPageBuilderProvider),
        );
      },
      loading:
          () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
      error:
          (_, __) =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
    );
  }
}
