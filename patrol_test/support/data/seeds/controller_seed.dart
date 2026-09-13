import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/device_binding.dart'
    as controller_domain;

/// 控制器域的设备绑定预置。写入绑定不会发起蓝牙扫描或连接。
abstract final class ControllerSeed {
  static const deviceId = 'patrol-fake-device';
  static const deviceName = 'OMAO Patrol';
  static Future<void> seedBinding(ProviderContainer container) async {
    await container
        .read(controllerRepositoryProvider)
        .saveDeviceBinding(
          controller_domain.DeviceBinding(
            deviceId: deviceId,
            deviceName: deviceName,
            boundAt: DateTime(2026, 1, 1),
          ),
        );
    container.invalidate(activeDeviceBindingProvider);
  }

  static Future<void> clearBinding(ProviderContainer container) async {
    await container.read(controllerRepositoryProvider).deactivateAllBindings();
    container.invalidate(activeDeviceBindingProvider);
  }

  /// 读回当前活动绑定，供 Patrol 在写入后断言真实仓库状态。
  static Future<controller_domain.DeviceBinding?> readbackBinding(
    ProviderContainer container,
  ) => container.read(controllerRepositoryProvider).getActiveDeviceBinding();
}
