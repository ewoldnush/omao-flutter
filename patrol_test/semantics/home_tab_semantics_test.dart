import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 阶段二 B 组：底部 Tab 与主页菜单锚点。
///
/// 依赖构建入口为「已登录 + 主页」。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest(
    'homepage.tab.01: bottom tabs are present and switchable',
    ($) async {
      await PatrolAppLauncher.launchHome($);

      // 三个 Tab 在任意选中状态下都应存在于语义树
      $.expectSemanticsIdVisible(SemanticsIds.tabHome);
      $.expectSemanticsIdVisible(SemanticsIds.tabMessage);
      $.expectSemanticsIdVisible(SemanticsIds.tabProfile);

      // 初始停在主页
      $.expectSemanticsIdSelected(SemanticsIds.tabHome, selected: true);

      await $.tapById(SemanticsIds.tabMessage);
      $.expectSemanticsIdSelected(SemanticsIds.tabMessage, selected: true);
      $.expectSemanticsIdSelected(SemanticsIds.tabHome, selected: false);

      await $.tapById(SemanticsIds.tabProfile);
      $.expectSemanticsIdSelected(SemanticsIds.tabProfile, selected: true);

      // 切回主页，保证用例结束时状态可预期
      await $.tapById(SemanticsIds.tabHome);
      $.expectSemanticsIdSelected(SemanticsIds.tabHome, selected: true);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'homepage.tab.02: home and exploration menu entries are present',
    ($) async {
      await PatrolAppLauncher.launchHome($);

      $.expectSemanticsIdVisible(SemanticsIds.homeMenuExploration);
      $.expectSemanticsIdVisible(SemanticsIds.homeMenuController);

      await $.tapById(SemanticsIds.homeMenuExploration);
      $.expectSemanticsIdVisible(SemanticsIds.explorationMenuResonance);
      $.expectSemanticsIdVisible(SemanticsIds.explorationMenuLinkedAudioDemo);

      await $.tapById(SemanticsIds.commonBack);
      $.expectSemanticsIdVisible(SemanticsIds.homeMenuExploration);
    },
    skip: skipUnlessHome,
  );
}
