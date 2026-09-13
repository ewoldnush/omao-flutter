import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/network/api_client.dart';

import '../data/fakes/patrol_fakes.dart';
import '../data/seeds/message_seed.dart';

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
}
