import '../models/device_history_record.dart';

/// 用户设备连接历史仓库。
///
/// 进剧情闸门需要判断当前账号是否曾经成功连接过任何 OMAO 设备：
/// - 后端只记录 GATT 连接成功，不记录“尝试扫描”，所以此仓库的真值
///   即为可信凭证。
/// - hasEverConnected() 会在拉取失败时抛错，由调用方决定降级策略
///   （例如剧情入口不应允许“静默放行”）。
abstract class DeviceHistoryRepository {
  /// 拉取当前登录用户的全部设备连接历史。
  Future<List<DeviceHistoryRecord>> fetchMyDevices();

  /// 当前账号是否曾经成功连接过设备。
  Future<bool> hasEverConnected();

  /// 上报"本次成功完成 GATT 连接"到后端 /userDevices。
  /// 控制器页 connect() 成功后调一次；失败不抛，只警告，
  /// 不要因为后端短暂不可用就破坏本地连接体验。
  ///
  /// [deviceSn] 优先使用 GATT DeviceInformation 的 SerialNumber
  /// （UUID=0x2A25），拿不到则退而用蓝牙 MAC / iOS UUID。
  Future<void> recordConnection({
    required String deviceSn,
    String? logicalDeviceId,
    String? platformDeviceId,
    String? deviceModel,
    String? brand,
  });
}
