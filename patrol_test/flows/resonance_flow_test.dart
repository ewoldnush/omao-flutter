import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/db_seed.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 共振页的音声列表、合集、排序与播放列表。
///
/// 数据由 [ResonanceSeed] 写入本地库，不依赖导入流程与真实音频文件。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest(
    'resonance.list.01: seeded audio entries render on the all tab',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final entryIds = await ResonanceSeed.seedEntries(container, count: 3);

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabAll);

      for (final id in entryIds) {
        await $.waitForSemanticsId(SemanticsIds.resonanceAudioItemFor(id));
      }
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.list.collection.01: seeded audio entries render in collection detail',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final seeded = await ResonanceSeed.seedCollection(
        container,
        entryCount: 3,
      );

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);
      await $.tapById(
        SemanticsIds.resonanceCollectionItemFor('${seeded.collectionId}'),
      );
      await $.waitForSemanticsId(
        SemanticsIds.resonanceAudioItemFor(seeded.entryIds.first),
      );

      for (final id in seeded.entryIds) {
        $.expectSemanticsIdVisible(SemanticsIds.resonanceAudioItemFor(id));
      }
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.collection.01: collection opens its detail screen',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final seeded = await ResonanceSeed.seedCollection(
        container,
        entryCount: 2,
      );

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);

      await $.tapById(
        SemanticsIds.resonanceCollectionItemFor('${seeded.collectionId}'),
      );

      await $.waitForSemanticsId(
        SemanticsIds.resonanceCollectionDetailPlayAll,
      );
      $.expectSemanticsIdVisible(SemanticsIds.resonanceCollectionDetailSort);

      // 合集内的音声应与预置一致
      for (final id in seeded.entryIds) {
        $.expectSemanticsIdVisible(SemanticsIds.resonanceAudioItemFor(id));
      }
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.collection.02: creating a collection persists it',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      // 不预置任何合集：这条要断言的是「从无到有」，留着旧数据反而看不出是新建的。
      await ResonanceSeed.clear(container);

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);

      await $.tapById(SemanticsIds.resonanceCollectionCreate);
      await $.enterText(
        $.semanticsId(SemanticsIds.resonanceCollectionNameField),
        'Patrol 新建合集',
      );
      await $.tapById(SemanticsIds.resonanceCollectionNameConfirm);
      await $.pumpAndSettle();

      final created = await ResonanceSeed.collections(container);
      expect(created, hasLength(1), reason: '应恰好新增一个合集');
      expect(created.single.title, 'Patrol 新建合集');

      // 落库之外还要真的渲染出来：id 由数据库分配，锚点只能回读后拼。
      await $.waitForSemanticsId(
        SemanticsIds.resonanceCollectionItemFor('${created.single.id}'),
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.collection.03: renaming and deleting a collection',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final seeded = await ResonanceSeed.seedCollection(
        container,
        title: 'Patrol 原名',
        entryCount: 1,
      );
      final card = SemanticsIds.resonanceCollectionItemFor(
        '${seeded.collectionId}',
      );

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);
      await $.waitForSemanticsId(card);

      // 重命名：动作面板与对话框都是新路由，逐个等出现再点。
      await $.tapById(
        SemanticsIds.resonanceCollectionMoreFor(seeded.collectionId),
      );
      await $.tapById(SemanticsIds.resonanceCollectionActionRename);
      // 对话框预填旧标题，enterText 会整体替换而不是追加。
      await $.enterText(
        $.semanticsId(SemanticsIds.resonanceCollectionNameField),
        'Patrol 改名后',
      );
      await $.tapById(SemanticsIds.resonanceCollectionNameConfirm);
      await $.pumpAndSettle();

      final renamed = await ResonanceSeed.collections(container);
      expect(renamed, hasLength(1), reason: '重命名不应改变合集数量');
      expect(renamed.single.id, seeded.collectionId, reason: '应是原地改名而非重建');
      expect(renamed.single.title, 'Patrol 改名后');

      // 删除：二次确认走通用弹窗。
      await $.tapById(
        SemanticsIds.resonanceCollectionMoreFor(seeded.collectionId),
      );
      await $.tapById(SemanticsIds.resonanceCollectionActionDelete);
      await $.tapById(SemanticsIds.commonDialogConfirm);

      await $.waitUntilSemanticsIdAbsent(card);
      expect(await ResonanceSeed.collections(container), isEmpty);

      // 合集里的音声不应被连带删除——删除弹窗明确承诺「音频文件不会被删除」。
      $.expectSemanticsIdVisible(SemanticsIds.resonanceTabAll);
      await $.tapById(SemanticsIds.resonanceTabAll);
      for (final id in seeded.entryIds) {
        await $.waitForSemanticsId(SemanticsIds.resonanceAudioItemFor(id));
      }
    },
    skip: skipUnlessHome,
  );

  /// 播放列表面板。
  ///
  /// 只做不触发播放的操作。点列表项会走到 `setSource` 去读真实文件，而预置数据的
  /// filePath 是假路径，必然抛错——要覆盖那条路径得先有真实音频，属于阶段四。
  patrolTest(
    // 描述保持单条字面量：构建期的用例发现按字面量取名，拼接写法有风险。
    'resonance.play.01: playlist panel supports removal and clear',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final uids = await PlaylistSeed.seed(container, count: 3);
      expect(uids, hasLength(3));

      await $.tapById(SemanticsIds.homeMenuResonance);

      // 播放列表里有内容后 mini player 才从 idle 变为可交互
      await $.tapById(SemanticsIds.resonanceMiniPlayerPlaylist);

      await $.waitForSemanticsId(SemanticsIds.resonancePlaylistRepeatMode);
      $.expectSemanticsIdVisible(SemanticsIds.resonancePlaylistClear);
      for (final uid in uids) {
        $.expectSemanticsIdVisible(SemanticsIds.resonancePlaylistItemFor(uid));
      }

      // 删当前项会让 removeFromPlaylist 自动切下一首，走 setSource 读假路径
      // 直接抛「音频文件 不存在」，所以这里挑一个非当前项。
      final currentUid = PlaylistSeed.currentUid(container);
      final removed = uids.firstWhere((uid) => uid != currentUid);
      final remaining = uids.where((uid) => uid != removed).toList();

      await $.tapById(SemanticsIds.resonancePlaylistRemoveFor(removed));
      await $.waitUntilSemanticsIdAbsent(
        SemanticsIds.resonancePlaylistItemFor(removed),
      );
      for (final uid in remaining) {
        $.expectSemanticsIdVisible(SemanticsIds.resonancePlaylistItemFor(uid));
      }

      // 清空是二次确认操作：先弹 showOmaoConfirmDialog，确认后才真的清。
      // 清空本身只调 stop()，不加载任何音源，因此安全。
      await $.tapById(SemanticsIds.resonancePlaylistClear);
      await $.tapById(SemanticsIds.commonDialogConfirm);
      for (final uid in remaining) {
        await $.waitUntilSemanticsIdAbsent(
          SemanticsIds.resonancePlaylistItemFor(uid),
        );
      }
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.play.03: mini player opens the full player screen',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      await PlaylistSeed.seed(container, count: 3);

      await $.tapById(SemanticsIds.homeMenuResonance);

      // 只要播放列表有当前项，封面就可点；不需要真的在播放。
      await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);

      await $.waitForSemanticsId(SemanticsIds.resonancePlayerPlayPause);
      $.expectSemanticsIdVisible(SemanticsIds.resonancePlayerSeek);
    },
    skip: skipUnlessHome,
  );

  /// 循环模式切换。
  ///
  /// 不需要真实音频：`cycleRepeatMode` 只改内存里的播放列表状态，附带的
  /// `setSingleTrackLooping` 是播放器的属性设置，不加载任何音源。
  patrolTest(
    'resonance.play.05: repeat mode cycles through every mode',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      await PlaylistSeed.seed(container, count: 3);

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceMiniPlayerPlaylist);
      await $.waitForSemanticsId(SemanticsIds.resonancePlaylistRepeatMode);

      // 模式没有独立的语义 flag，只体现在标签文案上（「播放模式：顺序播放」等）。
      final seen = <String>[
        $.semanticsIdLabel(SemanticsIds.resonancePlaylistRepeatMode),
      ];

      // 点满一圈应回到起点。写死圈数会在新增模式时静默漏测，所以用去重后的
      // 数量反推：一直点到标签重复为止，再断言走过的模式数与预期一致。
      for (var i = 0; i < 8; i++) {
        await $.tapById(SemanticsIds.resonancePlaylistRepeatMode);
        await $.tester.pump(const Duration(milliseconds: 100));
        final label = $.semanticsIdLabel(
          SemanticsIds.resonancePlaylistRepeatMode,
        );
        if (label == seen.first) {
          break;
        }
        expect(seen, isNot(contains(label)), reason: '模式不应在一圈内重复出现');
        seen.add(label);
      }

      expect(seen, hasLength(4), reason: 'RepeatMode 目前是四种模式');
      expect(
        $.semanticsIdLabel(SemanticsIds.resonancePlaylistRepeatMode),
        seen.first,
        reason: '点满一圈应回到起始模式',
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.rank.collections.01: collection list sorts by name and time',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      await ResonanceSeed.clear(container);
      final ids = [
        await ResonanceSeed.addCollection(container, title: 'Charlie 合集'),
        await ResonanceSeed.addCollection(container, title: 'Alpha 合集'),
        await ResonanceSeed.addCollection(container, title: 'Bravo 合集'),
      ];
      final charlie = SemanticsIds.resonanceCollectionItemFor(ids[0]);
      final alpha = SemanticsIds.resonanceCollectionItemFor(ids[1]);
      final bravo = SemanticsIds.resonanceCollectionItemFor(ids[2]);
      final collections = [charlie, alpha, bravo];

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);
      await $.waitForSemanticsId(charlie);
      await $.waitForSemanticsId(alpha);
      await $.waitForSemanticsId(bravo);

      expect($.semanticsIdsInVisualOrder(collections), [bravo, alpha, charlie]);

      await $.tapById(SemanticsIds.resonanceSort);
      await $.tapById(SemanticsIds.resonanceSortAlphabeticalAsc);
      await $.tapById(SemanticsIds.resonanceSortDone);
      await $.pumpAndSettle();
      expect($.semanticsIdsInVisualOrder(collections), [alpha, bravo, charlie]);

      await $.tapById(SemanticsIds.resonanceSort);
      await $.tapById(SemanticsIds.resonanceSortTimeAsc);
      await $.tapById(SemanticsIds.resonanceSortDone);
      await $.pumpAndSettle();
      expect($.semanticsIdsInVisualOrder(collections), [charlie, alpha, bravo]);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.rank.01: choosing a sort option reorders the audio list',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );

      // 标题顺序与插入顺序刻意错开：插入序（= 时间序）是 C/A/B，字母序是 A/B/C。
      // 两者一致的话，即使排序完全没生效用例也会通过。
      final ids = await ResonanceSeed.seedEntries(
        container,
        titles: ['Charlie', 'Alpha', 'Bravo'],
      );
      final charlie = SemanticsIds.resonanceAudioItemFor(ids[0]);
      final alpha = SemanticsIds.resonanceAudioItemFor(ids[1]);
      final bravo = SemanticsIds.resonanceAudioItemFor(ids[2]);
      final all = [charlie, alpha, bravo];

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabAll);
      await $.waitForSemanticsId(charlie);

      // 默认 SortMode.timeDesc（provider 不持久化，每次启动都是它），
      // 即最后插入的排最前。
      expect(
        $.semanticsIdsInVisualOrder(all),
        [bravo, alpha, charlie],
        reason: '进入时应是时间倒序',
      );

      await $.tapById(SemanticsIds.resonanceSort);
      await $.tapById(SemanticsIds.resonanceSortAlphabeticalAsc);
      $.expectSemanticsIdSelected(
        SemanticsIds.resonanceSortAlphabeticalAsc,
        selected: true,
      );
      await $.tapById(SemanticsIds.resonanceSortDone);

      await $.pumpAndSettle();
      expect(
        $.semanticsIdsInVisualOrder(all),
        [alpha, bravo, charlie],
        reason: '选了 A-Z 后应变成字母正序',
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.rank.collection.01: choosing a sort option reorders audio in collection detail',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final seeded = await ResonanceSeed.seedCollection(
        container,
        titles: ['Charlie', 'Alpha', 'Bravo'],
      );
      final charlie = SemanticsIds.resonanceAudioItemFor(seeded.entryIds[0]);
      final alpha = SemanticsIds.resonanceAudioItemFor(seeded.entryIds[1]);
      final bravo = SemanticsIds.resonanceAudioItemFor(seeded.entryIds[2]);
      final all = [charlie, alpha, bravo];

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);
      await $.tapById(
        SemanticsIds.resonanceCollectionItemFor('${seeded.collectionId}'),
      );
      await $.waitForSemanticsId(charlie);

      expect($.semanticsIdsInVisualOrder(all), [bravo, alpha, charlie]);

      await $.tapById(SemanticsIds.resonanceCollectionDetailSort);
      await $.tapById(SemanticsIds.resonanceSortAlphabeticalAsc);
      await $.tapById(SemanticsIds.resonanceSortDone);
      await $.pumpAndSettle();
      expect($.semanticsIdsInVisualOrder(all), [alpha, bravo, charlie]);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.rank.02: sort options are mutually exclusive',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );

      final ids = await ResonanceSeed.seedEntries(
        container,
        titles: ['Charlie', 'Alpha', 'Bravo'],
      );
      final charlie = SemanticsIds.resonanceAudioItemFor(ids[0]);
      final alpha = SemanticsIds.resonanceAudioItemFor(ids[1]);
      final bravo = SemanticsIds.resonanceAudioItemFor(ids[2]);
      final all = [charlie, alpha, bravo];

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabAll);
      await $.waitForSemanticsId(charlie);

      // 字母倒序
      await $.tapById(SemanticsIds.resonanceSort);
      await $.tapById(SemanticsIds.resonanceSortAlphabeticalDesc);
      // 互斥：选中一个，其余三个都必须回到未选中，否则面板会出现两个高亮项。
      $.expectSemanticsIdSelected(
        SemanticsIds.resonanceSortAlphabeticalDesc,
        selected: true,
      );
      for (final other in [
        SemanticsIds.resonanceSortAlphabeticalAsc,
        SemanticsIds.resonanceSortTimeAsc,
        SemanticsIds.resonanceSortTimeDesc,
      ]) {
        $.expectSemanticsIdSelected(other, selected: false);
      }
      await $.tapById(SemanticsIds.resonanceSortDone);

      await $.pumpAndSettle();
      expect(
        $.semanticsIdsInVisualOrder(all),
        [charlie, bravo, alpha],
        reason: '选了 Z-A 后应变成字母倒序',
      );

      // 时间正序 = 插入顺序，正好与字母序完全错开，能区分两种排序。
      await $.tapById(SemanticsIds.resonanceSort);
      await $.tapById(SemanticsIds.resonanceSortTimeAsc);
      await $.tapById(SemanticsIds.resonanceSortDone);

      await $.pumpAndSettle();
      expect(
        $.semanticsIdsInVisualOrder(all),
        [charlie, alpha, bravo],
        reason: '时间正序应回到插入顺序',
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.rank.collection.02: reverse and time sort audio in collection detail',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final seeded = await ResonanceSeed.seedCollection(
        container,
        titles: ['Charlie', 'Alpha', 'Bravo'],
      );
      final charlie = SemanticsIds.resonanceAudioItemFor(seeded.entryIds[0]);
      final alpha = SemanticsIds.resonanceAudioItemFor(seeded.entryIds[1]);
      final bravo = SemanticsIds.resonanceAudioItemFor(seeded.entryIds[2]);
      final all = [charlie, alpha, bravo];

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);
      await $.tapById(
        SemanticsIds.resonanceCollectionItemFor('${seeded.collectionId}'),
      );
      await $.waitForSemanticsId(charlie);

      await $.tapById(SemanticsIds.resonanceCollectionDetailSort);
      await $.tapById(SemanticsIds.resonanceSortAlphabeticalDesc);
      $.expectSemanticsIdSelected(
        SemanticsIds.resonanceSortAlphabeticalDesc,
        selected: true,
      );
      for (final other in [
        SemanticsIds.resonanceSortAlphabeticalAsc,
        SemanticsIds.resonanceSortTimeAsc,
        SemanticsIds.resonanceSortTimeDesc,
      ]) {
        $.expectSemanticsIdSelected(other, selected: false);
      }
      await $.tapById(SemanticsIds.resonanceSortDone);
      await $.pumpAndSettle();
      expect($.semanticsIdsInVisualOrder(all), [charlie, bravo, alpha]);

      await $.tapById(SemanticsIds.resonanceCollectionDetailSort);
      await $.tapById(SemanticsIds.resonanceSortTimeAsc);
      await $.tapById(SemanticsIds.resonanceSortDone);
      await $.pumpAndSettle();
      expect($.semanticsIdsInVisualOrder(all), [charlie, alpha, bravo]);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.rank.collection.03: collection detail sort sheet closes on background tap',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final seeded = await ResonanceSeed.seedCollection(container, entryCount: 1);

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);
      await $.tapById(
        SemanticsIds.resonanceCollectionItemFor('${seeded.collectionId}'),
      );
      await $.waitForSemanticsId(
        SemanticsIds.resonanceCollectionDetailSort,
      );

      await $.tapById(SemanticsIds.resonanceCollectionDetailSort);
      await $.waitForSemanticsId(SemanticsIds.resonanceSortDone);
      await $.tester.tapAt(const Offset(10, 10));
      await $.pumpAndSettle();
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceSortDone);
    },
    skip: skipUnlessHome,
  );

  /// 多选态的进入与退出。
  ///
  /// 只验证选中与取消，**不点删除**：那会真的删库并删文件，且删除是不可逆的
  /// 破坏性操作，留给专门的用例配合独立数据。
  patrolTest(
    'resonance.rank.03: long press enters selection mode and clear exits',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      final ids = await ResonanceSeed.seedEntries(container, count: 3);
      final first = SemanticsIds.resonanceAudioItemFor(ids[0]);
      final second = SemanticsIds.resonanceAudioItemFor(ids[1]);

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabAll);
      await $.waitForSemanticsId(first);

      // 非多选态下条目没有 checked 状态，工具栏也不存在。
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceSelectionClear);

      await $.longPressById(first);
      await $.waitForSemanticsId(SemanticsIds.resonanceSelectionClear);
      $.expectSemanticsIdChecked(first, checked: true);
      $.expectSemanticsIdChecked(second, checked: false);

      // 多选态下单击是「加选」而不是播放，所以这一步不会碰音频文件。
      await $.tapById(second);
      $.expectSemanticsIdChecked(second, checked: true);

      await $.tapById(SemanticsIds.resonanceSelectionClear);
      await $.waitUntilSemanticsIdAbsent(SemanticsIds.resonanceSelectionClear);

      // 条目仍在，只是回到普通态（checked 随之消失，不再是 true/false）。
      $.expectSemanticsIdVisible(first);
      $.expectSemanticsIdVisible(second);
    },
    skip: skipUnlessHome,
  );
}
