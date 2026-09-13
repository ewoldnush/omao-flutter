import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/data/seeds/message_seed.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 阶段二 D 组：消息页锚点。
///
/// 列表数据由 [MessageSeed] 直接写入本地库，不依赖登录态与后端。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest('messages.01: mark-all-read is present and tappable', ($) async {
    final container = await PatrolAppLauncher.launchHome(
      $,
      overrides: PatrolOverrides.localMessages(),
      activateTestUser: true,
    );
    await MessageSeed.clear(container);

    await $.tapById(SemanticsIds.tabMessage);
    await $.waitForSemanticsId(SemanticsIds.messageMarkAllRead);

    // 空列表下点击也应是幂等的，不能崩。
    await $.tapById(SemanticsIds.messageMarkAllRead);
    $.expectSemanticsIdVisible(SemanticsIds.messageMarkAllRead);
  }, skip: skipUnlessHome);

  patrolTest('messages.02: seeded messages render as list items', ($) async {
    final container = await PatrolAppLauncher.launchHome(
      $,
      overrides: PatrolOverrides.localMessages(),
      activateTestUser: true,
    );
    final ids = await MessageSeed.seed(container, unread: 2, read: 1);

    await $.tapById(SemanticsIds.tabMessage);

    for (final id in ids) {
      await $.waitForSemanticsId(SemanticsIds.messageItemFor('$id'));
    }
  }, skip: skipUnlessHome);

  patrolTest('messages.03: mark-all-read clears the unread count', ($) async {
    final container = await PatrolAppLauncher.launchHome(
      $,
      overrides: PatrolOverrides.localMessages(),
      activateTestUser: true,
    );
    final ids = await MessageSeed.seed(container, unread: 2, read: 1);

    await $.tapById(SemanticsIds.tabMessage);
    await $.waitForSemanticsId(SemanticsIds.messageItemFor('${ids.first}'));

    expect(await MessageSeed.unreadCount(container), 2);

    await $.tapById(SemanticsIds.messageMarkAllRead);
    await $.pumpAndSettle();

    expect(await MessageSeed.unreadCount(container), 0);
    // 已读之后条目仍在列表里，只是未读态消失。
    $.expectSemanticsIdVisible(SemanticsIds.messageItemFor('${ids.first}'));
  }, skip: skipUnlessHome);

  patrolTest('messages.04: message detail opens and scrolls normally', (
    $,
  ) async {
    final container = await PatrolAppLauncher.launchHome(
      $,
      overrides: PatrolOverrides.localMessages(),
      activateTestUser: true,
    );
    final ids = await MessageSeed.seed(
      container,
      unread: 1,
      read: 0,
      longBody: true,
    );

    await $.tapById(SemanticsIds.tabMessage);
    final itemId = SemanticsIds.messageItemFor('${ids.first}');
    await $.waitForSemanticsId(itemId);
    await $.tapById(itemId);

    await $.waitForSemanticsId(SemanticsIds.messageDetailScroll);
    final scrollable = find.descendant(
      of: $.semanticsId(SemanticsIds.messageDetailScroll),
      matching: find.byType(Scrollable),
    );
    await $.scrollToEnd(scrollable);
  }, skip: skipUnlessHome);
}
