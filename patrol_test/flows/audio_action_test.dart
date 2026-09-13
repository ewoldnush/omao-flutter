import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/presentation/widgets/mini_player_bar.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/data/seeds/resonance_seed.dart';
import '../support/patrol_extensions.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/semantics_ids.dart';

/// 音声条目「更多」面板里的各项操作。
///
/// 每个操作在**「全部」Tab** 与**合集详情页**各写一条：面板是同一个组件（合集侧只是
/// 多传 `collectionId`），但两个页面的列表构建方式、刷新来源都不同——「全部」是
/// `ListView.builder` 懒加载、合集详情是 `SingleChildScrollView` 全量构建，操作完之后
/// 谁负责刷新也不是同一个 provider。只测一侧只能保证回调逻辑没坏，保证不了另一侧的页面
/// 能正确反映结果。
///
/// 全程不点条目本体：点了会走 `_loadEntry` → `setSource` 去读真实文件，而预置的
/// filePath 是假路径，必然抛错。面板里的操作则都只碰数据库与内存状态。
///
/// **导出**不在覆盖范围：`ExportService` 会真的读音频文件打包，假路径下只能走到失败
/// 分支，测不出正向流程。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  /// 进共振页「全部」Tab 并预置 [count] 条音声，返回它们的 id。
  Future<({ProviderContainer handle, List<int> ids})> openAllTab(
    PatrolIntegrationTester $, {
    int count = 3,
    List<String>? titles,
    bool waitForLastEntry = false,
  }) async {
    final context = await PatrolTestContext.startHome(
      $,
      caseId: 'resonance.audio.all',
    );
    final container = context.container;
    context.addCleanup(() => ResonanceSeed.clear(container));
    final ids = await ResonanceSeed.seedEntries(
      container,
      count: count,
      titles: titles,
    );

    await $.tapById(SemanticsIds.homeMenuResonance);
    await $.tapById(SemanticsIds.resonanceTabAll);
    await $.waitForSemanticsId(
      SemanticsIds.resonanceAudioItemFor(
        waitForLastEntry ? ids.last : ids.first,
      ),
    );
    return (handle: container, ids: ids);
  }

  /// 预置一个含 [count] 条音声的合集并进入它的详情页。
  ///
  /// [extraCollections] 是额外的空合集标题，供「加入其他合集」类用例挑选目标。
  Future<({ProviderContainer handle, int collectionId, List<int> ids})>
  openCollectionDetail(
    PatrolIntegrationTester $, {
    int count = 3,
    List<String>? titles,
    List<String> extraCollections = const [],
    bool waitForLastEntry = false,
  }) async {
    final context = await PatrolTestContext.startHome(
      $,
      caseId: 'resonance.audio.collection',
    );
    final container = context.container;
    context.addCleanup(() => ResonanceSeed.clear(container));
    final ids = await ResonanceSeed.seedEntries(
      container,
      count: count,
      titles: titles,
    );
    final collectionId = await ResonanceSeed.addCollection(
      container,
      title: '当前合集',
      entryIds: ids,
    );
    for (final title in extraCollections) {
      await ResonanceSeed.addCollection(container, title: title);
    }

    await $.tapById(SemanticsIds.homeMenuResonance);
    await $.tapById(SemanticsIds.resonanceTabCollection);
    await $.tapById(SemanticsIds.resonanceCollectionItemFor('$collectionId'));
    await $.waitForSemanticsId(
      SemanticsIds.resonanceAudioItemFor(
        waitForLastEntry ? ids.last : ids.first,
      ),
    );
    return (handle: container, collectionId: collectionId, ids: ids);
  }

  Future<void> expectLastEntryAboveMiniPlayer(
    PatrolIntegrationTester $,
    String lastEntryId,
    Finder scrollable,
  ) async {
    final last = $.semanticsId(lastEntryId);
    // 全部 Tab 是懒加载 ListView，底部条目在首次 build 时还不存在，使用公共
    // 扩展按实时 maxScrollExtent 滚动，同时允许目标在滚动过程中被构建。
    await $.scrollUntilSemanticsIdVisible(
      lastEntryId,
      scrollable,
      delta: const Offset(0, -600),
    );

    final lastBottom = $.tester.getBottomLeft(last).dy;
    final miniPlayerTop = $.tester.getTopLeft(find.byType(MiniPlayerBar)).dy;
    expect(
      lastBottom,
      lessThanOrEqualTo(miniPlayerTop),
      reason: '列表末条不能被 mini player 遮挡',
    );
  }

  // ---------------------------------------------------------------- 面板开合

  patrolTest(
    'resonance.audio.all.01: more sheet opens and dismisses on outside tap',
    ($) async {
      final ctx = await openAllTab($);
      final target = ctx.ids.first;

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.waitForSemanticsId(SemanticsIds.resonanceAudioActionRename);
      // 「全部」下的末项是删除音频，没有「移除音频」。
      $.expectSemanticsIdVisible(SemanticsIds.resonanceAudioActionDelete);
      $.expectSemanticsIdAbsent(
        SemanticsIds.resonanceAudioActionRemoveFromCollection,
      );

      // 面板从底部弹出，左上角必定落在 barrier 上，那里没有可点控件。
      await $.tester.tapAt(const Offset(10, 10));
      await $.pumpAndSettle();
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceAudioActionRename);
      $.expectSemanticsIdVisible(SemanticsIds.resonanceAudioItemFor(target));
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.audio.collection.01: more sheet in a collection swaps the last action',
    ($) async {
      final ctx = await openCollectionDetail($);
      final target = ctx.ids.first;

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.waitForSemanticsId(SemanticsIds.resonanceAudioActionRename);
      // 与「全部」正好相反：有「移除音频」、没有「删除音频」。
      $.expectSemanticsIdVisible(
        SemanticsIds.resonanceAudioActionRemoveFromCollection,
      );
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceAudioActionDelete);

      await $.tester.tapAt(const Offset(10, 10));
      await $.pumpAndSettle();
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceAudioActionRename);
      $.expectSemanticsIdVisible(SemanticsIds.resonanceAudioItemFor(target));
    },
    skip: skipUnlessHome,
  );

  // ------------------------------------------------------------------ 重命名

  patrolTest(
    'resonance.audio.all.02: rename applies on confirm and is a no-op on cancel',
    ($) async {
      final ctx = await openAllTab($, titles: ['Patrol 原名', '旁观者']);
      final container = ctx.handle;
      final target = ctx.ids.first;

      // 先走取消：改了输入但点取消，库里必须没变。
      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionRename);
      await $.enterText(
        $.semanticsId(SemanticsIds.resonanceCollectionNameField),
        '不该生效的名字',
      );
      await $.tapById(SemanticsIds.resonanceCollectionNameCancel);
      await $.pumpAndSettle();

      var titles =
          (await ResonanceSeed.entries(
            container,
          )).map((row) => row.title).toList();
      expect(titles, ['Patrol 原名', '旁观者'], reason: '取消不应写库');

      // 再走确认。
      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionRename);
      await $.enterText(
        $.semanticsId(SemanticsIds.resonanceCollectionNameField),
        'Patrol 改名后',
      );
      await $.tapById(SemanticsIds.resonanceCollectionNameConfirm);
      await $.pumpAndSettle();

      titles =
          (await ResonanceSeed.entries(
            container,
          )).map((row) => row.title).toList();
      expect(titles, ['Patrol 改名后', '旁观者']);
      // 另一条不能被顺带改掉，也不该多出或少掉记录。
      expect(await ResonanceSeed.entries(container), hasLength(2));
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.audio.collection.02: rename inside a collection updates the entry',
    ($) async {
      final ctx = await openCollectionDetail(
        $,
        count: 2,
        titles: ['Patrol 原名', '旁观者'],
      );
      final container = ctx.handle;
      final target = ctx.ids.first;

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionRename);
      await $.enterText(
        $.semanticsId(SemanticsIds.resonanceCollectionNameField),
        'Patrol 合集内改名',
      );
      await $.tapById(SemanticsIds.resonanceCollectionNameConfirm);
      await $.pumpAndSettle();

      final titles =
          (await ResonanceSeed.entries(
            container,
          )).map((row) => row.title).toList();
      expect(titles, ['Patrol 合集内改名', '旁观者']);
      // 改的是音声本身而非合集关联，合集成员不该有任何变化。
      expect(
        await ResonanceSeed.entryIdsIn(container, ctx.collectionId),
        ctx.ids,
      );
      // 详情页刷新走的是 watchEntriesForCollection，条目必须还在页面上。
      $.expectSemanticsIdVisible(SemanticsIds.resonanceAudioItemFor(target));
    },
    skip: skipUnlessHome,
  );

  // ------------------------------------------------------------ 加入已有合集

  patrolTest(
    'resonance.audio.all.03: adding to existing collections supports multi select',
    ($) async {
      final ctx = await openAllTab($, count: 2);
      final container = ctx.handle;
      final target = ctx.ids.first;
      final left = await ResonanceSeed.addCollection(container, title: '左合集');
      final right = await ResonanceSeed.addCollection(container, title: '右合集');

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionAddToCollection);

      // 一次勾两个：多选是这条用例的重点，只勾一个的话和单选没区别。
      await $.tapById(SemanticsIds.resonanceCollectionPickerItemFor(left));
      await $.tapById(SemanticsIds.resonanceCollectionPickerItemFor(right));
      $.expectSemanticsIdChecked(
        SemanticsIds.resonanceCollectionPickerItemFor(left),
        checked: true,
      );
      await $.tapById(SemanticsIds.resonanceCollectionPickerDone);
      await $.pumpAndSettle();

      expect(await ResonanceSeed.entryIdsIn(container, left), [target]);
      expect(await ResonanceSeed.entryIdsIn(container, right), [target]);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.audio.collection.03: picker marks the current collection as added',
    ($) async {
      final ctx = await openCollectionDetail(
        $,
        count: 2,
        extraCollections: ['另一个合集'],
      );
      final container = ctx.handle;
      final target = ctx.ids.first;
      final others =
          (await ResonanceSeed.collections(
            container,
          )).where((collection) => collection.id != ctx.collectionId).toList();
      expect(others, hasLength(1));
      final destination = others.single.id;

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionAddToCollection);
      await $.waitForSemanticsId(
        SemanticsIds.resonanceCollectionPickerItemFor(destination),
      );

      // 所在合集会被标成「已添加」并禁点，防止重复关联。禁用态没有独立 flag，
      // 只体现在语义标签里。
      expect(
        $.semanticsIdLabel(
          SemanticsIds.resonanceCollectionPickerItemFor(ctx.collectionId),
        ),
        contains('已添加'),
      );

      await $.tapById(
        SemanticsIds.resonanceCollectionPickerItemFor(destination),
      );
      await $.tapById(SemanticsIds.resonanceCollectionPickerDone);
      await $.pumpAndSettle();

      expect(await ResonanceSeed.entryIdsIn(container, destination), [target]);
      // 原合集保持原样，加入别处不等于搬走。
      expect(
        await ResonanceSeed.entryIdsIn(container, ctx.collectionId),
        ctx.ids,
      );
    },
    skip: skipUnlessHome,
  );

  // ------------------------------------------------------------ 选择器内新建

  patrolTest(
    'resonance.audio.all.04: creating a collection from the picker adds the entry',
    ($) async {
      final ctx = await openAllTab($, count: 2);
      final container = ctx.handle;
      final target = ctx.ids.first;

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionAddToCollection);

      // 选择器里的新建入口与合集 Tab 的新建卡片是两个锚点，别混用。
      await $.tapById(SemanticsIds.resonanceCollectionPickerNew);
      await $.enterText(
        $.semanticsId(SemanticsIds.resonanceCollectionNameField),
        'Patrol 顺手新建',
      );
      await $.tapById(SemanticsIds.resonanceCollectionNameConfirm);
      await $.pumpAndSettle();

      // 新建后会直接关掉选择器，无需再点「完成」。
      final created = await ResonanceSeed.collections(container);
      expect(created, hasLength(1));
      expect(created.single.title, 'Patrol 顺手新建');
      expect(
        await ResonanceSeed.entryIdsIn(container, created.single.id),
        [target],
        reason: '新建合集应当场把该音声放进去',
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.audio.collection.04: creating a collection from within a collection',
    ($) async {
      final ctx = await openCollectionDetail($, count: 2);
      final container = ctx.handle;
      final target = ctx.ids.first;

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionAddToCollection);
      await $.tapById(SemanticsIds.resonanceCollectionPickerNew);
      await $.enterText(
        $.semanticsId(SemanticsIds.resonanceCollectionNameField),
        'Patrol 合集内新建',
      );
      await $.tapById(SemanticsIds.resonanceCollectionNameConfirm);
      await $.pumpAndSettle();

      final created =
          (await ResonanceSeed.collections(
            container,
          )).where((collection) => collection.id != ctx.collectionId).toList();
      expect(created, hasLength(1));
      expect(created.single.title, 'Patrol 合集内新建');
      expect(await ResonanceSeed.entryIdsIn(container, created.single.id), [
        target,
      ]);
      expect(
        await ResonanceSeed.entryIdsIn(container, ctx.collectionId),
        ctx.ids,
        reason: '原合集不受影响',
      );
    },
    skip: skipUnlessHome,
  );

  // -------------------------------------------------------- 加入当前播放列表

  /// `addToCurrentPlaylist` 只改内存列表并更新 `currentEntry`，**不会** setSource，
  /// 所以假路径下是安全的。
  patrolTest(
    'resonance.audio.all.05: adding to the current playlist enqueues the entry',
    ($) async {
      final ctx = await openAllTab($, count: 2);

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(ctx.ids.first));
      await $.tapById(SemanticsIds.resonanceAudioActionAddToPlaylist);
      await $.pumpAndSettle();

      // 从播放列表面板确认，而不是只看 mini player：面板才是列表内容的真实呈现。
      await $.tapById(SemanticsIds.resonanceMiniPlayerPlaylist);
      await $.waitForSemanticsId(SemanticsIds.resonancePlaylistRepeatMode);

      // 列表项 uid 是运行时生成的，锚点后缀写不死，改为断言「恰好一项」。
      expect(
        $.semanticsIdsWithPrefix('resonance.playlist.item.'),
        hasLength(1),
        reason: '只加了一条，列表里就该只有一条',
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.audio.collection.05: adding to the playlist from a collection',
    ($) async {
      final ctx = await openCollectionDetail($, count: 2);

      // 分两次加入，顺带验证「加入播放列表」不是覆盖式的整合集替换。
      await $.tapById(SemanticsIds.resonanceAudioMoreFor(ctx.ids.first));
      await $.tapById(SemanticsIds.resonanceAudioActionAddToPlaylist);
      await $.pumpAndSettle();
      await $.tapById(SemanticsIds.resonanceAudioMoreFor(ctx.ids.last));
      await $.tapById(SemanticsIds.resonanceAudioActionAddToPlaylist);
      await $.pumpAndSettle();

      await $.tapById(SemanticsIds.resonanceMiniPlayerPlaylist);
      await $.waitForSemanticsId(SemanticsIds.resonancePlaylistRepeatMode);
      expect(
        $.semanticsIdsWithPrefix('resonance.playlist.item.'),
        hasLength(2),
      );
    },
    skip: skipUnlessHome,
  );

  // ---------------------------------------------------------- 删除 / 移除

  /// 删除音频只在「全部」下有入口。
  ///
  /// 刻意让被删条目**是播放列表里唯一一项**：删当前项时 `removeFromPlaylist` 会
  /// 尝试加载下一首，只有一项时没有下一首，因此不会 setSource 读假路径。
  patrolTest(
    'resonance.audio.all.06: deleting an entry clears its collection and playlist',
    ($) async {
      final ctx = await openAllTab($, count: 2);
      final container = ctx.handle;
      final target = ctx.ids.first;
      final survivor = ctx.ids.last;
      final collectionId = await ResonanceSeed.addCollection(
        container,
        title: 'Patrol 合集',
        entryIds: ctx.ids,
      );

      // 先加进播放列表，才能验证删除会连带把它从列表里摘掉。
      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionAddToPlaylist);
      await $.pumpAndSettle();

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionDelete);
      await $.tapById(SemanticsIds.commonDialogConfirm);
      await $.waitUntilSemanticsIdAbsent(
        SemanticsIds.resonanceAudioItemFor(target),
      );

      // 三处都要清干净：音声表、合集关联、播放列表。
      final remaining = await ResonanceSeed.entries(container);
      expect(remaining.map((row) => row.id), [survivor]);
      expect(
        await ResonanceSeed.entryIdsIn(container, collectionId),
        [survivor],
        reason: '被删音声必须从它所在的合集里一并移除',
      );

      expect(
        container.read(playlistServiceProvider).currentPlaylist.items,
        isEmpty,
        reason: '被删音声必须从当前播放列表里摘掉',
      );
    },
    skip: skipUnlessHome,
  );

  /// 从合集里移除音频，只在合集详情下有入口。
  ///
  /// 与删除是两回事：只删关联行，音声本身与其它合集都不受影响。
  patrolTest(
    'resonance.audio.collection.06: removing from a collection keeps the entry elsewhere',
    ($) async {
      final ctx = await openCollectionDetail($, count: 2);
      final container = ctx.handle;
      final target = ctx.ids.first;
      // 同一条音声同时属于两个合集，才能验证「只从当前这个移除」。
      final elsewhere = await ResonanceSeed.addCollection(
        container,
        title: '不该受影响的合集',
        entryIds: [target],
      );

      await $.tapById(SemanticsIds.resonanceAudioMoreFor(target));
      await $.tapById(SemanticsIds.resonanceAudioActionRemoveFromCollection);
      await $.tapById(SemanticsIds.commonDialogConfirm);
      await $.waitUntilSemanticsIdAbsent(
        SemanticsIds.resonanceAudioItemFor(target),
      );

      expect(await ResonanceSeed.entryIdsIn(container, ctx.collectionId), [
        ctx.ids.last,
      ]);
      expect(await ResonanceSeed.entryIdsIn(container, elsewhere), [
        target,
      ], reason: '另一个合集不该受影响');
      expect(
        (await ResonanceSeed.entries(container)).map((row) => row.id),
        ctx.ids,
        reason: '移除只删关联，音声本身必须还在',
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.audio.all.08: long all-tab list scrolls above mini player',
    ($) async {
      final ctx = await openAllTab($, count: 20, waitForLastEntry: true);
      await expectLastEntryAboveMiniPlayer(
        $,
        SemanticsIds.resonanceAudioItemFor(ctx.ids.first),
        find.byType(ListView).last,
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.audio.collection.08: long collection list scrolls above mini player',
    ($) async {
      final ctx = await openCollectionDetail(
        $,
        count: 20,
        waitForLastEntry: true,
      );
      await expectLastEntryAboveMiniPlayer(
        $,
        SemanticsIds.resonanceAudioItemFor(ctx.ids.first),
        find.byType(SingleChildScrollView).last,
      );
    },
    skip: skipUnlessHome,
  );
}
