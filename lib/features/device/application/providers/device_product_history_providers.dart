import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/storage/user_storage_service.dart';
import '../../data/device_product_history_repository_impl.dart';
import '../../domain/repositories/device_product_history_repository.dart';

final deviceProductHistoryRepositoryProvider =
    Provider<DeviceProductHistoryRepository>((ref) {
      final storage = ref.watch(userStorageNotifierProvider).requireValue;
      return DeviceProductHistoryRepositoryImpl(
        storage.db.userDao,
        writeCoordinator: storage.writeCoordinator,
      );
    });
