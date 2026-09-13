import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/patrol_extensions.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/semantics_ids.dart';

/// 真 App 首屏冒烟：dart-define 决定入口，不匹配的用例会被跳过。
///
/// 入口常量在 `scripts/patrol_smoke.sh` 的 `DART_DEFINES` 数组里配置。
void main() {
  patrolTest(
    'smoke.app.01: home route launches and exposes home tab',
    ($) async {
      await PatrolAppLauncher.launchHome($);
      $.expectSemanticsIdVisible(SemanticsIds.tabHome);
    },
    skip: !PatrolDartDefines.launchesHome,
  );

  patrolTest(
    'smoke.app.02: login route launches and exposes send-code',
    ($) async {
      await PatrolTestContext.startLogin($, caseId: 'smoke.app.02');
      $.expectSemanticsIdVisible(SemanticsIds.authLoginSendCode);
    },
    skip: !PatrolDartDefines.launchesLogin,
  );
}
