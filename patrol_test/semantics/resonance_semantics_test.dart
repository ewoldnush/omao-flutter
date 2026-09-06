import 'dart:ui' show Offset;

import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 共振页的基础导航：进入、返回、Tab 切换与排序面板开合。
///
/// 都不需要预置数据——验证的是页面骨架与导航，不涉及列表内容。
/// 列表、合集、排序结果与播放列表见 `flows/resonance_flow_test.dart`。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest(
    'resonance.basic.01: resonance screen reachable from home menu',
    ($) async {
      await PatrolAppLauncher.launchHome($);
      await $.tapById(SemanticsIds.homeMenuResonance);

      await $.waitForSemanticsId(SemanticsIds.resonanceSort);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.basic.02: sort sheet opens and closes',
    ($) async {
      await PatrolAppLauncher.launchHome($);
      await $.tapById(SemanticsIds.homeMenuResonance);

      await $.tapById(SemanticsIds.resonanceSort);
      await $.waitForSemanticsId(SemanticsIds.resonanceSortDone);

      await $.tapById(SemanticsIds.resonanceSortDone);
      await $.waitForSemanticsId(SemanticsIds.resonanceSort);
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceSortDone);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.basic.03: back button returns to home',
    ($) async {
      await PatrolAppLauncher.launchHome($);
      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.waitForSemanticsId(SemanticsIds.resonanceSort);

      await $.tapById(SemanticsIds.commonBack);

      // 回到主页的判据取主页专有的菜单入口，而不是底部 Tab——Tab 在共振页也在，
      // 拿它判断的话「压根没返回」也会通过。
      await $.waitForSemanticsId(SemanticsIds.homeMenuResonance);
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceSort);
    },
    skip: skipUnlessHome,
  );

  /// 点面板外的空白关闭排序面板。
  ///
  /// 与 basic.02 的「点完成」是两条独立路径：`showModalBottomSheet` 的
  /// barrier 关闭走的是 Navigator 的 pop，不经过面板自己的按钮回调。
  patrolTest(
    'resonance.basic.04: tapping outside dismisses the sort sheet',
    ($) async {
      await PatrolAppLauncher.launchHome($);
      await $.tapById(SemanticsIds.homeMenuResonance);

      await $.tapById(SemanticsIds.resonanceSort);
      await $.waitForSemanticsId(SemanticsIds.resonanceSortDone);

      // 面板从底部弹出，屏幕左上角必定落在 barrier 上；那里没有任何可点控件，
      // 所以这一下只会触发关闭，不会误触发别的操作。
      await $.tester.tapAt(const Offset(10, 10));
      await $.pumpAndSettle();

      await $.waitForSemanticsId(SemanticsIds.resonanceSort);
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceSortDone);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.basic.05: collection tab swaps the tab-specific controls',
    ($) async {
      await PatrolAppLauncher.launchHome($, activateTestUser: true);
      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.waitForSemanticsId(SemanticsIds.resonanceImportEntry);

      await $.tapById(SemanticsIds.resonanceTabCollection);

      // 「新建合集」卡片只在合集 Tab 出现，用它确认切换真的生效。
      await $.waitForSemanticsId(SemanticsIds.resonanceCollectionCreate);
      // 导入入口只在「全部」Tab 显示（头栏按 tabController.index 切换），
      // 它还在就说明只是内容换了、Tab 没真的切过去。
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceImportEntry);

      await $.tapById(SemanticsIds.resonanceTabAll);
      await $.waitForSemanticsId(SemanticsIds.resonanceImportEntry);
    },
    skip: skipUnlessHome,
  );

  /// 合集 Tab 下的排序面板。
  ///
  /// 两个 Tab 共用同一个排序按钮与 `sortModeNotifierProvider`，但合集走的是
  /// `_sortCollections` 而非 `_sortEntries`，面板本身也可能被 Tab 切换影响，
  /// 所以这条路径值得单独验一次开合。
  patrolTest(
    'resonance.basic.06: sort sheet works on the collection tab',
    ($) async {
      await PatrolAppLauncher.launchHome($, activateTestUser: true);
      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);
      await $.waitForSemanticsId(SemanticsIds.resonanceCollectionCreate);

      await $.tapById(SemanticsIds.resonanceSort);
      await $.waitForSemanticsId(SemanticsIds.resonanceSortDone);
      await $.tapById(SemanticsIds.resonanceSortDone);
      await $.waitForSemanticsId(SemanticsIds.resonanceSort);
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceSortDone);

      // 再走一遍点空白关闭，确认这条路径不因 Tab 而异。
      await $.tapById(SemanticsIds.resonanceSort);
      await $.waitForSemanticsId(SemanticsIds.resonanceSortDone);
      await $.tester.tapAt(const Offset(10, 10));
      await $.pumpAndSettle();
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceSortDone);
    },
    skip: skipUnlessHome,
  );
}
