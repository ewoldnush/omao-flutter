import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/storage/user_storage_service.dart';
import '../../data/device_product_history_repository_impl.dart';
import '../../domain/models/device_product_history.dart';
import '../../domain/repositories/device_product_history_repository.dart';

final deviceProductHistoryRepositoryProvider =
    Provider<DeviceProductHistoryRepository>((ref) {
      final storage = ref.watch(userStorageNotifierProvider).requireValue;
      return DeviceProductHistoryRepositoryImpl(
        storage.db.userDao,
        writeCoordinator: storage.writeCoordinator,
      );
    });

/// Local history of products that connected successfully for the current
/// account. It is historical evidence only, never an online-device catalog or
/// an output-target candidate.
final deviceProductHistoryProvider =
    FutureProvider.autoDispose<List<DeviceProductHistory>>(
      (ref) =>
          ref
              .watch(deviceProductHistoryRepositoryProvider)
              .getConnectedProductHistories(),
    );
