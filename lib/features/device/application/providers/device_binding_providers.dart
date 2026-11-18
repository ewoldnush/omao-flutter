import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/storage/user_storage_service.dart';
import '../../data/device_binding_repository_impl.dart';
import '../../domain/models/device_binding.dart';
import '../../domain/repositories/device_binding_repository.dart';

final deviceBindingRepositoryProvider = Provider<DeviceBindingRepository>((
  ref,
) {
  final storage = ref.watch(userStorageNotifierProvider).requireValue;
  return DeviceBindingRepositoryImpl(
    storage.db.userDao,
    writeCoordinator: storage.writeCoordinator,
  );
});

final deviceBindingByLogicalDeviceProvider = FutureProvider.autoDispose
    .family<DeviceBinding?, String>((ref, logicalDeviceId) {
      return ref
          .watch(deviceBindingRepositoryProvider)
          .getByLogicalDeviceId(logicalDeviceId);
    });

final activeDeviceBindingsProvider =
    FutureProvider.autoDispose<List<DeviceBinding>>(
      (ref) => ref.watch(deviceBindingRepositoryProvider).getActiveBindings(),
    );
