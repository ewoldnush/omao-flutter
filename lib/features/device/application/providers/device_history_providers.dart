import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/network/api_client.dart';
import '../../data/device_history_repository_impl.dart';
import '../../domain/repositories/device_history_repository.dart';

part 'device_history_providers.g.dart';

@Riverpod(keepAlive: true)
DeviceHistoryRepository deviceHistoryRepository(Ref ref) {
  return DeviceHistoryRepositoryImpl(ref.watch(apiClientProvider));
}

/// 当前账号是否曾经成功连接过设备（剧情入场闸门的关键凭证）。
///
/// 使用 FutureProvider，便于在 Story 入口异步等待 + 显示加载态；
/// 同时 keepAlive 保证多次进入剧情列表不会反复发起请求。
@Riverpod(keepAlive: true)
Future<bool> hasEverConnectedDevice(Ref ref) async {
  final repo = ref.watch(deviceHistoryRepositoryProvider);
  return repo.hasEverConnected();
}
