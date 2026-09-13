import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/permission/application/providers/permission_providers.dart';
import 'package:omao_app/features/permission/domain/repositories/permission_repository.dart';

import '../data/fakes/patrol_fakes.dart';
import '../data/seeds/message_seed.dart';
import '../media_fixtures.dart';

/// 可复用的 Patrol 外部边界组合。
///
/// 每个方法只替换不可控边界；页面、路由、Notifier、本地数据库和文件系统仍由
/// 真 App 执行。用例应优先选择这里的命名组合，而非在 flow 中临时拼 override。
abstract final class PatrolOverrides {
  /// bypass 登录主页：避免认证恢复和任何 HTTP 请求干扰测试用户会话。
  static List<Override> homeOffline() => [
    fakeAuthOverride().override,
    apiClientProvider.overrideWithValue(PatrolOfflineApiClient()),
  ];

  /// 注册/验证码流程：返回替身，供用例断言页面实际提交的手机号和验证码。
  static ({Override override, FakeAuthRepository fake}) registration() =>
      fakeAuthOverride();

  /// 个人中心及反馈流程：返回替身，供用例断言提交内容与更新检查分支。
  static ({Override override, FakeProfileRepository fake}) profile() =>
      fakeProfileOverride();

  /// 消息页仅使用真实本地库，不触发远程同步。
  static List<Override> localMessages() => [MessageSeed.localOnly];

  /// 导入流程：只替换系统文件选择器，媒体分析、复制与入库仍执行真实代码。
  static List<Override> importFiles(List<String> files) => [
    fakeImportOverride(files: files),
  ];

  /// 设备激活流程：替换外部权限码校验，保留页面表单和导航。
  static List<Override> deviceActivation(PermissionRepository repository) => [
    permissionRepositoryProvider.overrideWithValue(repository),
  ];

  /// 控制器离线场景：禁用真实 BLE 与 HTTP，但保留控制器页面、仓库和本地绑定。
  ///
  /// 返回 BLE 替身，调用方可通过 [PatrolBleConnectionManager.writes] 对实际控制
  /// 输出进行断言。`connected: true` 用于波形和强度操作；默认覆盖未连接页面。
  static ({List<Override> overrides, PatrolBleConnectionManager ble})
  controllerOffline({bool connected = false, ApiClient? apiClient}) {
    final ble = PatrolBleConnectionManager(connected: connected);
    return (
      overrides: [
        bleConnectionManagerProvider.overrideWithValue(ble),
        apiClientProvider.overrideWithValue(
          apiClient ?? PatrolOfflineApiClient(),
        ),
      ],
      ble: ble,
    );
  }
}
