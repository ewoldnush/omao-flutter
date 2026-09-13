import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 阶段三 F3 / F4：个人中心的两条短路径。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  /// F4：只验证导航与入口锚点，不触发改密码 / 退出登录 / 注销等有副作用的操作。
  patrolTest(
    'F4: account security entries are reachable from profile',
    ($) async {
      await PatrolTestContext.startHome($, caseId: 'profile.security.entries');

      await $.tapById(SemanticsIds.tabProfile);
      await $.tapById(SemanticsIds.profileAccountSecurity);

      await $.waitForSemanticsId(SemanticsIds.profileSecurityChangePassword);
      $.expectSemanticsIdVisible(SemanticsIds.profileSecurityPhone);
      $.expectSemanticsIdVisible(SemanticsIds.profileSecurityLogout);
      $.expectSemanticsIdVisible(SemanticsIds.profileSecurityDeactivate);
    },
    skip: skipUnlessHome,
  );

  /// F3：反馈**真提交**。阶段二 C3 只测到输入，这里补上提交与回退。
  ///
  /// 后端由 [FakeProfileRepository] 顶替：真接口打不通，也不该在回归里往线上
  /// 灌测试数据。替身只决定网络返回什么，表单校验与导航仍是真实代码。
  patrolTest(
    'F3: feedback submits its content and returns to profile',
    ($) async {
      const content = 'Patrol 回归测试提交的反馈';

      final profile = PatrolOverrides.profile();
      await PatrolTestContext.startHome(
        $,
        caseId: 'profile.feedback.submit',
        overrides: [profile.override],
      );

      await $.tapById(SemanticsIds.tabProfile);
      await $.tapById(SemanticsIds.profileFeedback);

      await $.waitForSemanticsId(SemanticsIds.profileFeedbackInput);
      // 内容为空时提交按钮的语义节点是 disabled 且没有 onTap，点了不会触发，
      // 所以必须先填内容——这既是产品行为，也是用例能往下走的前提。
      await $.enterText(
        $.semanticsId(SemanticsIds.profileFeedbackInput),
        content,
      );
      await $.tapById(SemanticsIds.profileFeedbackSubmit);

      // 页面确实把输入原样交给了仓库
      expect(profile.fake.submittedFeedback, [content]);

      // 成功后反馈页出栈，回到个人中心
      await $.waitForSemanticsId(SemanticsIds.profileAccountSecurity);
      $.expectSemanticsIdAbsent(SemanticsIds.profileFeedbackSubmit);
    },
    skip: skipUnlessHome,
  );
}
