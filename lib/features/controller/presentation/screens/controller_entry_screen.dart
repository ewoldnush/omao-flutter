import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/storage/user_storage_service.dart';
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
  ProviderSubscription<AsyncValue<List<ControllerProduct>>>?
  _productsSubscription;

  @override
  void initState() {
    super.initState();
    _productsSubscription = ref.listenManual(
      connectedControllerProductsProvider,
      (_, next) {
        if (!next.hasError) return;
        final error = next.error!;
        final stackTrace = next.stackTrace!;
        AppLogger().error(
          '[ControllerEntry] failed to load controller products',
          error: error,
          stackTrace: stackTrace,
        );
        if (kDebugMode) {
          debugPrint('[ControllerEntry] $error');
          debugPrintStack(stackTrace: stackTrace);
        }
      },
    );
  }

  @override
  void dispose() {
    _productsSubscription?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final productsAsync = ref.watch(connectedControllerProductsProvider);
    final storageEpoch = ref.watch(userStorageEpochProvider);

    return productsAsync.when(
      data: (products) {
        _lastSuccessfulProducts = _ControllerProductsSnapshot(
          storageEpoch: storageEpoch,
          products: products,
        );
        return _buildProductsPage(products, storageEpoch);
      },
      loading: () {
        final lastSuccessfulProducts = _lastSuccessfulProducts;
        if (lastSuccessfulProducts?.storageEpoch == storageEpoch) {
          return _buildProductsPage(
            lastSuccessfulProducts!.products,
            storageEpoch,
          );
        }
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      },
      error:
          (error, __) => Scaffold(
            body: Center(
              child: Semantics(
                identifier: 'controller.entry.load-failure',
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('控制器加载失败'),
                    if (kDebugMode) ...[
                      const SizedBox(height: 8),
                      Text(
                        '$error',
                        key: const ValueKey('controller.entry.load-error'),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const ValueKey('controller.entry.retry-load'),
                      onPressed: () {
                        unawaited(
                          ref
                              .read(userStorageNotifierProvider.notifier)
                              .retryRestoreFromCache(),
                        );
                        ref.invalidate(connectedControllerProductsProvider);
                      },
                      child: const Text('重新加载'),
                    ),
                  ],
                ),
              ),
            ),
          ),
    );
  }

  Widget _buildProductsPage(
    List<ControllerProduct> products,
    int storageEpoch,
  ) {
    if (products.isEmpty) return const FirstConnectionScreen();
    return ControllerScreen(
      key: ValueKey('controller.screen.storage-epoch.$storageEpoch'),
      products: products,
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
