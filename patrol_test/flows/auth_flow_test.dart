import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 阶段四 L1：注册 → 验证码 → 设置密码 → 首页。
///
/// 配置 `PATROL_ROUTE=register` 后运行 `bash scripts/patrol_test.sh`（与 home / login 组互斥，
/// 一次构建只有一套 dart-define）。
///
/// 网络层由 [FakeAuthRepository] 顶替，因为真实验证码走短信通道、内容在用例里
/// 取不到，整条链路在自动化下不可达。导航与页面校验仍是真实代码。
void main() {
  final skipUnlessRegister = !PatrolDartDefines.launchesRegister;

  const phone = '13800000000';
  const username = 'patrol_l1';
  // 设置密码页要求 ≥ 8 位，短了会被自己的校验挡下。
  const password = 'patrol12345';

  patrolTest(
    'L1: register through verification and password setup lands on home',
    ($) async {
      final auth = PatrolOverrides.registration();
      await PatrolTestContext.startRegister(
        $,
        caseId: 'auth.register.l1',
        overrides: [auth.override],
      );

      // --- 第一步：注册页填手机号并请求验证码 ---
      await $.enterText(
        $.semanticsId(SemanticsIds.authRegisterPhoneField),
        phone,
      );
      // 未勾协议时 _sendCodeAndNavigate 会弹 toast 直接 return，
      // 按钮点了也不会发码，这是真实的产品前置而不是测试细节。
      await $.tapById(SemanticsIds.authAgreementToggle);
      $.expectSemanticsIdChecked(
        SemanticsIds.authAgreementToggle,
        checked: true,
      );

      await $.tapById(SemanticsIds.authRegisterSendCode);

      // 页面确实把输入传到了仓库，而不是发了个空号码
      expect(auth.fake.sentCodePhones, [phone]);

      // --- 第二步：验证码页 ---
      await $.waitForSemanticsId(SemanticsIds.authVerificationCode);
      $.expectSemanticsIdVisible(SemanticsIds.authVerificationResend);

      // 六位输入框是一个整体锚点，填满即自动提交，没有确认按钮。
      await $.enterText(
        $.semanticsId(SemanticsIds.authVerificationCode),
        auth.fake.expectedCode,
      );

      // --- 第三步：设置密码页 ---
      await $.waitForSemanticsId(SemanticsIds.authSetupPasswordSubmit);
      await $.enterText(
        $.semanticsId(SemanticsIds.authSetupPasswordUsername),
        username,
      );
      await $.enterText(
        $.semanticsId(SemanticsIds.authSetupPasswordPassword),
        password,
      );
      await $.tapById(SemanticsIds.authSetupPasswordSubmit);

      // --- 落地首页 ---
      // 提交里的 updateNickname / updateAvatar 会真打网络并失败，但页面把它们
      // 按非致命处理，不应影响导航。
      await PatrolAppLauncher.waitForHomeScreen($);
      $.expectSemanticsIdVisible(SemanticsIds.tabProfile);
    },
    skip: skipUnlessRegister,
  );
}
