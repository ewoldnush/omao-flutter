import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/patrol_extensions.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/semantics_ids.dart';

/// 阶段二 A 组：登录页锚点。
///
/// 需要用 `OMAO_DEBUG_ROUTE=login` 构建，与主页组不是同一次构建。
/// 配置 `PATROL_ROUTE=login` 后运行 `bash scripts/patrol_test.sh`。
void main() {
  final skipUnlessLogin = !PatrolDartDefines.launchesLogin;

  patrolTest('A1: login screen anchors are present', ($) async {
    await PatrolTestContext.startLogin($, caseId: 'auth.login.anchors');

    $.expectSemanticsIdVisible(SemanticsIds.authLoginPhoneField);
    $.expectSemanticsIdVisible(SemanticsIds.authLoginSendCode);
    $.expectSemanticsIdVisible(SemanticsIds.authAgreementToggle);
  }, skip: skipUnlessLogin);

  patrolTest('A2: phone input and agreement toggle respond', ($) async {
    await PatrolTestContext.startLogin($, caseId: 'auth.login.input-agreement');

    await $.enterText(
      $.semanticsId(SemanticsIds.authLoginPhoneField),
      '13800138000',
    );

    final before = $.semanticsIdIsChecked(SemanticsIds.authAgreementToggle);
    await $.tapById(SemanticsIds.authAgreementToggle);
    $.expectSemanticsIdChecked(
      SemanticsIds.authAgreementToggle,
      checked: !before,
    );

    // 不点发送验证码，避免真发短信。
    $.expectSemanticsIdVisible(SemanticsIds.authLoginSendCode);
  }, skip: skipUnlessLogin);
}
