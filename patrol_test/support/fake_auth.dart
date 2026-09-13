import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/session/account_security_operation_scope.dart';
import 'package:omao_app/core/storage/token_storage.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_result.dart';
import 'package:omao_app/features/auth/domain/repositories/auth_repository.dart';

/// 认证链路的假实现，供阶段四 L1（注册 → 验证码 → 设置密码）使用。
///
/// 为什么必须替身：真实发送验证码依赖短信通道，验证码内容无法在用例里取得，
/// 整条链路在自动化里不可达。`authRepositoryProvider` 是唯一的网络接缝——
/// `AuthNotifier` 的每个方法都从它取仓库，替换掉它就完全控制了这条链路。
///
/// 替身只负责「网络返回什么」，导航、状态流转、页面校验仍走真实代码，
/// 因此这条用例验的依然是产品逻辑，而不是替身自己。
class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.expectedCode = '123456'});

  /// 用例里要输入的验证码。真实短信不可得，这里约定一个固定值。
  final String expectedCode;

  /// 记录被调用过的手机号，用例可据此断言页面确实把输入传了下来。
  final List<String> sentCodePhones = [];

  /// 注册成功后返回的用户。id 非空，`registerOnly` 会用它 `switchUser`，
  /// 本地库因此可用，与真实注册后的状态一致。
  static const registeredUser = User(
    id: 'patrol_l1_user',
    phone: '13800000000',
    nickname: null,
    needsPasswordSetup: false,
  );

  @override
  Future<void> sendVerificationCode(
    String phone, {
    bool isRegister = false,
  }) async {
    sentCodePhones.add(phone);
  }

  @override
  Future<User> register({
    required String phone,
    required String code,
    String? password,
  }) async {
    if (code != expectedCode) {
      throw StateError('unexpected code: $code');
    }
    return registeredUser.copyWith(phone: phone);
  }

  @override
  Future<User> loginWithCode({
    required String phone,
    required String code,
  }) async {
    if (code != expectedCode) {
      throw StateError('unexpected code: $code');
    }
    return registeredUser.copyWith(phone: phone);
  }

  @override
  Future<User> loginWithPassword({
    required String phone,
    required String password,
  }) async {
    return registeredUser.copyWith(phone: phone);
  }

  @override
  Future<void> setupPassword({
    required String password,
    required CapturedAuthRequest request,
  }) async {}

  @override
  Future<VerificationResult> verifyIdentity({
    required String name,
    required String idNumber,
    required CapturedAuthRequest request,
  }) {
    throw UnimplementedError('L1 不覆盖实名认证');
  }

  @override
  Future<void> logout({TokenClearTarget? credentials}) async {}

  /// 返回 null 至关重要：`AuthNotifier._init()` 启动时会调它，
  /// 一旦返回非空用户，路由守卫会立刻把测试从注册页重定向到首页。
  @override
  Future<User?> getCurrentUser() async => null;

  @override
  Future<void> saveToken(String token) async {}

  @override
  Future<void> clearToken() async {}

  @override
  Future<String?> getToken() async => null;
}

/// 把认证仓库换成 [FakeAuthRepository]，并把替身交还给用例做断言。
({Override override, FakeAuthRepository fake}) fakeAuthOverride() {
  final fake = FakeAuthRepository();
  return (override: authRepositoryProvider.overrideWithValue(fake), fake: fake);
}
