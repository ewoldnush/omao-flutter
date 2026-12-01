import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/storage/user_storage_service.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../device/application/control/device_control_actions.dart';
import '../../../device/domain/models/device_connection_state.dart';
import '../../../device/application/providers/device_product_history_providers.dart';
import '../services/controller_entry_focus_policy.dart';
import 'controller_providers.dart';
import '../../presentation/models/controller_product.dart';

/// Increments after a confirmed product connection is persisted locally.
///
/// Keeping this signal separate from the read provider lets the connection
/// flow publish a refresh without eagerly opening user storage merely to
/// invalidate an otherwise unobserved product list.
final controllerProductHistoryReadRefreshProvider = StateProvider<int>(
  (ref) => 0,
);

/// The current account's controller products, in stable UI display order.
///
/// This intentionally represents products that have connected successfully at
/// least once. It is not a current BLE connection or active device-binding
/// state. Waiting for user storage preserves loading and failure states for
/// [ControllerEntryScreen] instead of presenting either as an empty list.
final connectedControllerProductsProvider =
    FutureProvider<List<ControllerProduct>>((ref) async {
      ref.watch(userStorageEpochProvider);
      ref.watch(controllerProductHistoryReadRefreshProvider);
      await _awaitUserStorage(ref);

      final histories =
          await ref
              .read(deviceProductHistoryRepositoryProvider)
              .getConnectedProductHistories();
      final connectedProducts =
          histories
              .map(
                (history) =>
                    ControllerProduct.fromOmaoProductId(history.product),
              )
              .toSet();

      return ControllerProduct.values
          .where(connectedProducts.contains)
          .toList(growable: false);
    });

/// The sole presentation order for Controller products.
///
/// Product history answers only which pages may be displayed. This provider
/// applies the product catalogue order once so neither entry routing nor the
/// PageView needs to infer order from BLE timing or product-specific branches.
final controllerProductPresentationOrderProvider =
    Provider<List<ControllerProduct>>((ref) {
      final visibleProducts =
          ref.watch(connectedControllerProductsProvider).valueOrNull ??
          const <ControllerProduct>[];
      return _orderControllerProducts(visibleProducts);
    });

/// Read-only external-entry facts for one Controller product.
///
/// A non-zero slider alone is deliberately insufficient: the product must
/// currently own a granted preset output for an exact ready runtime target.
final controllerProductEntryFactsProvider = Provider.family<
  ControllerProductEntryFacts,
  ControllerProduct
>((ref, product) {
  final runtimeMatches = ref
      .watch(deviceConnectionRuntimeCatalogProvider)
      .devices
      .where((runtime) => runtime.product == product.productId)
      .toList(growable: false);
  final runtime = runtimeMatches.length == 1 ? runtimeMatches.single : null;
  final isConnected = runtime?.connectionState == DeviceConnectionState.ready;
  final outputState = ref.watch(
    controllerProductOutputControlStateProvider(product.productId),
  );
  final hasPresetGrant =
      outputState?.status == DeviceOutputControlStatus.granted &&
      outputState?.activeOwner == DeviceOutputOwner.preset;
  final hasPositiveStrength =
      isConnected && hasPresetGrant
          ? switch (product) {
            ControllerProduct.omaoOne =>
              ref.watch(oneControllerStateNotifierProvider).swingIntensity >
                      0 ||
                  ref
                          .watch(oneControllerStateNotifierProvider)
                          .vibrationIntensity >
                      0,
            ControllerProduct.omaoMio =>
              ref.watch(mioControllerStateNotifierProvider).intensity > 0,
          }
          : false;
  return ControllerProductEntryFacts(
    hasActiveStrengthOutput:
        isConnected && hasPresetGrant && hasPositiveStrength,
    isConnected: isConnected,
  );
});

List<ControllerProduct> _orderControllerProducts(
  Iterable<ControllerProduct> products,
) {
  final visibleProducts = products.toSet();
  return List<ControllerProduct>.unmodifiable(
    ControllerProduct.values.where(visibleProducts.contains),
  );
}

Future<UserStorageService> _awaitUserStorage(Ref ref) {
  final current = ref.read(userStorageNotifierProvider);
  if (current.hasValue) {
    return Future<UserStorageService>.value(current.requireValue);
  }
  if (current.hasError) {
    return Future<UserStorageService>.error(
      current.error!,
      current.stackTrace!,
    );
  }

  final completer = Completer<UserStorageService>();
  final subscription = ref.listen<AsyncValue<UserStorageService>>(
    userStorageNotifierProvider,
    (_, next) {
      if (next.hasValue && !completer.isCompleted) {
        completer.complete(next.requireValue);
      } else if (next.hasError && !completer.isCompleted) {
        completer.completeError(next.error!, next.stackTrace!);
      }
    },
  );
  ref.onDispose(subscription.close);
  return completer.future;
}
