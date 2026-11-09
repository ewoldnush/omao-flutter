import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/storage/user_storage_service.dart';
import '../../../device/application/providers/device_product_history_providers.dart';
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

Future<UserStorageService> _awaitUserStorage(Ref ref) {
  final completer = Completer<UserStorageService>();
  void completeFrom(AsyncValue<UserStorageService> value) {
    if (completer.isCompleted) return;
    if (value.hasValue) {
      completer.complete(value.requireValue);
    } else if (value.hasError) {
      completer.completeError(value.error!, value.stackTrace!);
    }
  }

  final subscription = ref.listen<AsyncValue<UserStorageService>>(
    userStorageNotifierProvider,
    (_, next) => completeFrom(next),
  );
  ref.onDispose(subscription.close);

  // `ref.listen` does not emit the current state. Re-read after subscribing
  // so an already-completed storage initialization is observed as well.
  completeFrom(ref.read(userStorageNotifierProvider));
  return completer.future;
}
