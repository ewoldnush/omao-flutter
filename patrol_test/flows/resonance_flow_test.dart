import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/file_manager.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/play_settings_providers.dart';
import 'package:omao_app/features/resonance/application/services/play_settings_storage.dart';
import 'package:omao_app/features/resonance/domain/models/playlist.dart';
import 'package:patrol/patrol.dart';

import '../../test_support/fixtures/fixture_protocol.dart';
import '../support/fixture_store.dart';
import '../support/app_launcher.dart';
import '../support/data/seeds/resonance_seed.dart';
import '../support/media_fixtures.dart';
import '../support/patrol_extensions.dart';
import '../support/resonance_fixture_scenarios.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/semantics_ids.dart';
import '../support/ui/resonance_actions.dart';

/// 共振页的音声列表、合集、排序与播放列表。
///
/// 数据由 [ResonanceSeed] 写入本地库，不依赖导入流程与真实音频文件。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;
  final skipFixtureTests = skipUnlessHome || FixtureStore.shouldSkip;

  patrolTest(
    'resonance.list.01: seeded audio entries render on the all tab',
    ($) async {
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.list.01',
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.list.collection.01',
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.collection.01',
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

      await $.waitForSemanticsId(SemanticsIds.resonanceCollectionDetailPlayAll);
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.collection.02',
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.collection.03',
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.play.01',
      );
      final uids = await PlaylistSeed.seed(container, count: 3);
      expect(uids, hasLength(3));

      await $.tapById(SemanticsIds.homeMenuResonance);

      // 播放列表里有内容后 mini player 才从 idle 变为可交互
      await ResonanceActions.waitForMiniPlayerReady($, container);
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.play.03',
      );
      await PlaylistSeed.seed(container, count: 3);

      await $.tapById(SemanticsIds.homeMenuResonance);

      // 只要播放列表有当前项，封面就可点；不需要真的在播放。
      await ResonanceActions.waitForMiniPlayerReady($, container);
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.play.05',
      );
      await PlaylistSeed.seed(container, count: 3);

      await $.tapById(SemanticsIds.homeMenuResonance);
      await ResonanceActions.waitForMiniPlayerReady($, container);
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.rank.collections.01',
      );
      await ResonanceSeed.clear(container);
      final base = DateTime(2026, 1, 1);
      final ids = [
        await ResonanceSeed.addCollection(
          container,
          title: 'Charlie 合集',
          createdAt: base,
        ),
        await ResonanceSeed.addCollection(
          container,
          title: 'Alpha 合集',
          createdAt: base.add(const Duration(minutes: 1)),
        ),
        await ResonanceSeed.addCollection(
          container,
          title: 'Bravo 合集',
          createdAt: base.add(const Duration(minutes: 2)),
        ),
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.rank.01',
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
      expect($.semanticsIdsInVisualOrder(all), [
        bravo,
        alpha,
        charlie,
      ], reason: '进入时应是时间倒序');

      await $.tapById(SemanticsIds.resonanceSort);
      await $.tapById(SemanticsIds.resonanceSortAlphabeticalAsc);
      $.expectSemanticsIdSelected(
        SemanticsIds.resonanceSortAlphabeticalAsc,
        selected: true,
      );
      await $.tapById(SemanticsIds.resonanceSortDone);

      await $.pumpAndSettle();
      expect($.semanticsIdsInVisualOrder(all), [
        alpha,
        bravo,
        charlie,
      ], reason: '选了 A-Z 后应变成字母正序');
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.rank.collection.01: choosing a sort option reorders audio in collection detail',
    ($) async {
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.rank.collection.01',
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

  patrolTest('resonance.rank.02: sort options are mutually exclusive', (
    $,
  ) async {
    final container = await PatrolTestContext.startHomeContainer(
      $,
      caseId: 'resonance.rank.02',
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
    expect($.semanticsIdsInVisualOrder(all), [
      charlie,
      bravo,
      alpha,
    ], reason: '选了 Z-A 后应变成字母倒序');

    // 时间正序 = 插入顺序，正好与字母序完全错开，能区分两种排序。
    await $.tapById(SemanticsIds.resonanceSort);
    await $.tapById(SemanticsIds.resonanceSortTimeAsc);
    await $.tapById(SemanticsIds.resonanceSortDone);

    await $.pumpAndSettle();
    expect($.semanticsIdsInVisualOrder(all), [
      charlie,
      alpha,
      bravo,
    ], reason: '时间正序应回到插入顺序');
  }, skip: skipUnlessHome);

  patrolTest(
    'resonance.rank.collection.02: reverse and time sort audio in collection detail',
    ($) async {
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.rank.collection.02',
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.rank.collection.03',
      );
      final seeded = await ResonanceSeed.seedCollection(
        container,
        entryCount: 1,
      );

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.tapById(SemanticsIds.resonanceTabCollection);
      await $.tapById(
        SemanticsIds.resonanceCollectionItemFor('${seeded.collectionId}'),
      );
      await $.waitForSemanticsId(SemanticsIds.resonanceCollectionDetailSort);

      await $.tapById(SemanticsIds.resonanceCollectionDetailSort);
      await $.waitForSemanticsId(SemanticsIds.resonanceSortDone);
      await $.tester.tapAt(const Offset(10, 10));
      await $.pumpAndSettle();
      $.expectSemanticsIdAbsent(SemanticsIds.resonanceSortDone);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.play.09: removing the playing item follows each repeat mode',
    ($) async {
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.play.09',
      );

      // 先构造「单曲循环 + 列表只剩当前曲目」：需要先从两首中正常加载目标
      // 曲，再通过播放列表 UI 移除另一首，不能把未 setSource 的单项预置直接
      // 当作正在播放。
      final soleCaseUids = await _seedPlayablePlaylist($, container, count: 2);
      final solePlayingUid = soleCaseUids.first;
      final soleOtherUid = soleCaseUids.last;
      await _setRepeatModeForTest($, container, RepeatMode.single);
      await _startPlaylistItem($, container, solePlayingUid);

      await $.tapById(SemanticsIds.homeMenuResonance);
      await $.waitForSemanticsId(SemanticsIds.resonanceMiniPlayerPlaylist);
      await $.tapById(SemanticsIds.resonanceMiniPlayerPlaylist);
      await $.tapById(SemanticsIds.resonancePlaylistRemoveFor(soleOtherUid));
      await $.waitUntilSemanticsIdAbsent(
        SemanticsIds.resonancePlaylistItemFor(soleOtherUid),
      );
      await $.tapById(SemanticsIds.resonancePlaylistRemoveFor(solePlayingUid));
      await ResonanceActions.waitForPlayer(
        $,
        container,
        isPlaying: false,
        reason: '单曲循环且列表仅有当前曲目时，移除后应停止播放',
      );
      expect(
        container.read(playlistServiceProvider).currentPlaylist.isEmpty,
        isTrue,
        reason: '移除唯一曲目后播放列表应为空',
      );
      await $.tester.tapAt(const Offset(10, 10));
      await $.tester.pump(const Duration(milliseconds: 200));

      // 四种模式在「播放中」移除当前曲目后都应切到下一首并续播。
      const modes = [
        RepeatMode.listOne,
        RepeatMode.sequential,
        RepeatMode.shuffle,
        RepeatMode.single,
      ];
      for (final mode in modes) {
        await _seedPlayablePlaylist($, container);
        await _setRepeatModeForTest($, container, mode);
        // 切换到 shuffle 会保留当前曲目、但重排其余曲目；必须在模式生效后
        // 再读取「下一首」，不能沿用切换前的顺序。
        final playlist =
            container.read(playlistServiceProvider).currentPlaylist;
        final playingUid = playlist.currentItem!.uid;
        final expectedNextUid = playlist.items[playlist.currentIndex + 1].uid;
        await _startPlaylistItem($, container, playingUid);

        await $.waitForSemanticsId(SemanticsIds.resonanceMiniPlayerPlaylist);
        await $.tapById(SemanticsIds.resonanceMiniPlayerPlaylist);
        await $.waitForSemanticsId(
          SemanticsIds.resonancePlaylistRemoveFor(playingUid),
        );
        await $.tapById(SemanticsIds.resonancePlaylistRemoveFor(playingUid));
        await $.waitUntilSemanticsIdAbsent(
          SemanticsIds.resonancePlaylistItemFor(playingUid),
        );

        await ResonanceActions.waitForPlayer(
          $,
          container,
          entryUid: expectedNextUid,
          isPlaying: true,
          reason: '$mode 播放中移除当前曲目后应切到下一首并继续播放',
        );

        await $.tester.tapAt(const Offset(10, 10));
        await $.tester.pump(const Duration(milliseconds: 200));
      }

      // 单曲循环在暂停状态删除当前曲目：仍切到下一首，但必须保持暂停。
      await _seedPlayablePlaylist($, container);
      final pausedPlaylist =
          container.read(playlistServiceProvider).currentPlaylist;
      final pausedUid = pausedPlaylist.currentItem!.uid;
      final pausedExpectedNextUid =
          pausedPlaylist.items[pausedPlaylist.currentIndex + 1].uid;
      await _setRepeatModeForTest($, container, RepeatMode.single);
      await _startPlaylistItem($, container, pausedUid);
      await container.read(playerStateNotifierProvider.notifier).pause();
      await ResonanceActions.waitForPlayer(
        $,
        container,
        entryUid: pausedUid,
        isPlaying: false,
        reason: '测试前置：单曲循环目标曲目应已暂停',
      );

      await $.tapById(SemanticsIds.resonanceMiniPlayerPlaylist);
      await $.tapById(SemanticsIds.resonancePlaylistRemoveFor(pausedUid));
      await $.waitUntilSemanticsIdAbsent(
        SemanticsIds.resonancePlaylistItemFor(pausedUid),
      );
      await ResonanceActions.waitForPlayer(
        $,
        container,
        entryUid: pausedExpectedNextUid,
        isPlaying: false,
        reason: '单曲循环暂停时移除当前曲目后应切到下一首但保持暂停',
      );
    },
    skip: skipUnlessHome,
  );

  /// 非末项点击「下一首」：四种模式均切到列表后项；单曲循环仅影响曲终行为。
  patrolTest(
    'resonance.play.10: next advances every mode before the last item',
    ($) async {
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.play.10',
      );
      var playerScreenOpen = false;

      for (final mode in RepeatMode.values) {
        await _seedPlayablePlaylist($, container);
        final playlistService = container.read(playlistServiceProvider);
        await _setRepeatModeForTest($, container, mode);

        final before = playlistService.currentPlaylist;
        final currentUid = before.currentItem!.uid;
        final expectedUid = before.items[before.currentIndex + 1].uid;
        await _startPlaylistItem($, container, currentUid);

        if (!playerScreenOpen) {
          await $.tapById(SemanticsIds.homeMenuResonance);
          await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
          await $.waitForSemanticsId(SemanticsIds.resonancePlayerNext);
          playerScreenOpen = true;
        }
        await $.tapById(SemanticsIds.resonancePlayerNext);
        await ResonanceActions.waitForPlayer(
          $,
          container,
          entryUid: expectedUid,
          isPlaying: true,
          reason: '$mode 在非末项点击下一首后的当前曲目不正确',
        );
      }
    },
    skip: skipUnlessHome,
  );

  /// 末项点击「下一首」的边界规则：列表一次停止，其余模式回首；随机重建列表。
  patrolTest(
    'resonance.play.11: next at the last item respects stop loop and shuffle boundaries',
    ($) async {
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.play.11',
      );
      var playerScreenOpen = false;

      for (final mode in RepeatMode.values) {
        await _seedPlayablePlaylist($, container);
        final playlistService = container.read(playlistServiceProvider);
        await _setRepeatModeForTest($, container, mode);
        final lastUid = playlistService.currentPlaylist.items.last.uid;
        await _startPlaylistItem($, container, lastUid);

        if (!playerScreenOpen) {
          await $.tapById(SemanticsIds.homeMenuResonance);
          await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
          await $.waitForSemanticsId(SemanticsIds.resonancePlayerNext);
          playerScreenOpen = true;
        }
        await $.tapById(SemanticsIds.resonancePlayerNext);

        switch (mode) {
          case RepeatMode.single:
            final firstUid = playlistService.currentPlaylist.items.first.uid;
            await ResonanceActions.waitForPlayer(
              $,
              container,
              entryUid: firstUid,
              isPlaying: true,
              reason: '单曲循环在末项点击下一首应回到第一首播放',
            );
          case RepeatMode.listOne:
            final firstUid = playlistService.currentPlaylist.items.first.uid;
            await ResonanceActions.waitForPlayer(
              $,
              container,
              entryUid: firstUid,
              isPlaying: true,
              reason: '列表一次播放时在末项点击下一首应回到第一首并续播',
            );

            // 手动切歌不应把暂停状态变成播放：重新切到末项后暂停，再点下一首。
            await _startPlaylistItem($, container, lastUid);
            await container.read(playerStateNotifierProvider.notifier).pause();
            await ResonanceActions.waitForPlayer(
              $,
              container,
              entryUid: lastUid,
              isPlaying: false,
              reason: '列表一次暂停状态下的末项应已暂停',
            );
            await $.tapById(SemanticsIds.resonancePlayerNext);
            await ResonanceActions.waitForPlayer(
              $,
              container,
              entryUid: firstUid,
              isPlaying: false,
              reason: '列表一次暂停时在末项点击下一首应回到第一首但保持暂停',
            );
          case RepeatMode.sequential:
            final firstUid = playlistService.currentPlaylist.items.first.uid;
            await ResonanceActions.waitForPlayer(
              $,
              container,
              entryUid: firstUid,
              isPlaying: true,
              reason: '列表循环在末项点击下一首应回到第一首',
            );
          case RepeatMode.shuffle:
            await ResonanceActions.waitForPlayer(
              $,
              container,
              isPlaying: true,
              reason: '随机播放在末项点击下一首应继续播放',
            );
            final shuffled = playlistService.currentPlaylist;
            expect(shuffled.currentIndex, 0, reason: '随机播放应生成新列表并从首项开始');
            expect(
              shuffled.currentItem!.uid,
              isNot(lastUid),
              reason: '新随机列表的第一首不能仍是刚播完的末项',
            );
        }
      }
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
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'resonance.rank.03',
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

  patrolTest(
    'resonance.play.02: real fixture audio starts and mini player toggles pause',
    ($) async {
      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'resonance.play.02',
      );
      final container = context.container;
      final prepared = await ResonanceFixtureScenarios.preparePlayback(
        container,
        PatrolFixtureScenario.resonancePlay02,
      );

      await ResonanceActions.openEntryAndWaitPlaying(
        $,
        context,
        entryId: prepared.entryId,
        fixtures: prepared.fixtures,
      );
      final initialPosition =
          container.read(playerStateNotifierProvider).position;
      await ResonanceActions.waitForPositionAtLeast(
        $,
        context,
        initialPosition + const Duration(milliseconds: 300),
        reason: '真实音频播放后位置应持续推进',
        fixtures: prepared.fixtures,
      );

      await $.tapById(SemanticsIds.resonanceMiniPlayerPlayPause);
      await ResonanceActions.waitForEntryPlayback(
        $,
        context,
        entryId: prepared.entryId,
        isPlaying: false,
        reason: '点击 mini player 暂停后应停止播放',
        fixtures: prepared.fixtures,
      );
      await $.tapById(SemanticsIds.resonanceMiniPlayerPlayPause);
      await ResonanceActions.waitForEntryPlayback(
        $,
        context,
        entryId: prepared.entryId,
        isPlaying: true,
        reason: '再次点击 mini player 后应恢复播放',
        fixtures: prepared.fixtures,
      );
    },
    skip: skipFixtureTests,
  );

  patrolTest(
    'resonance.play.04: real fixture audio seeks from the full player',
    ($) async {
      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'resonance.play.04',
      );
      final container = context.container;
      final prepared = await ResonanceFixtureScenarios.preparePlayback(
        container,
        PatrolFixtureScenario.resonancePlay04,
      );

      await ResonanceActions.openEntryAndWaitPlaying(
        $,
        context,
        entryId: prepared.entryId,
        fixtures: prepared.fixtures,
      );
      await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
      await ResonanceActions.waitForSeekEnabled(
        $,
        context,
        fixtures: prepared.fixtures,
      );

      final before = container.read(playerStateNotifierProvider).position;
      final seek = $.semanticsId(SemanticsIds.resonancePlayerSeek);
      final bounds = $.tester.getRect(seek);
      await $.tester.tapAt(
        Offset(bounds.left + bounds.width * 0.65, bounds.center.dy),
      );
      await ResonanceActions.waitForPositionAtLeast(
        $,
        context,
        const Duration(seconds: 10),
        reason: '点击进度条中段后播放位置应跳至中段，而非停留在起点',
        fixtures: prepared.fixtures,
      );
      final after = container.read(playerStateNotifierProvider).position;
      expect(after, greaterThan(before), reason: '拖动进度条后位置应向前推进');
    },
    skip: skipFixtureTests,
  );

  patrolTest(
    'resonance.play.07: real fixture subtitle renders for its audio entry',
    ($) async {
      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'resonance.play.07',
      );
      final container = context.container;
      final prepared = await ResonanceFixtureScenarios.preparePlayback(
        container,
        PatrolFixtureScenario.resonancePlay07,
      );
      expect(prepared.subtitlePath, isNotNull, reason: '字幕场景必须准备 LRC 文件');

      await ResonanceActions.openEntryAndWaitPlaying(
        $,
        context,
        entryId: prepared.entryId,
        fixtures: prepared.fixtures,
      );
      await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
      await $.waitForSemanticsId(SemanticsIds.resonancePlayerDisplayMode);
      await $.tapById(SemanticsIds.resonancePlayerDisplayMode);

      final cues = prepared.subtitleCues.take(2).toList(growable: false);
      expect(
        cues,
        hasLength(2),
        reason: '字幕 fixture 至少应声明两个 expected.cues 验证点',
      );
      for (final cue in cues) {
        await ResonanceActions.seekAndAssertSubtitleCue(
          $,
          context,
          target: Duration(milliseconds: cue.atMs),
          text: cue.text,
          fixtures: prepared.fixtures,
        );
      }
    },
    skip: skipFixtureTests,
  );

  patrolTest(
    'resonance.play.06: custom timer cancel leaves it idle and confirm starts countdown',
    ($) async {
      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'resonance.play.06',
      );
      final container = context.container;
      final uid = (await _seedPlayablePlaylist($, container, count: 1)).single;
      await _startPlaylistItem($, container, uid);
      await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
      await $.waitForSemanticsId(SemanticsIds.resonancePlayerRepeatMode);

      await $.tapById(SemanticsIds.resonancePlayerRepeatMode);
      await $.waitForSemanticsId(SemanticsIds.resonancePlayerTimerCustom);
      await $.tapById(SemanticsIds.resonancePlayerTimerCustom);
      await $.waitForSemanticsId(SemanticsIds.resonancePlayerTimerCancel);
      await $.tapById(SemanticsIds.resonancePlayerTimerCancel);
      await $.waitUntilSemanticsIdAbsent(
        SemanticsIds.resonancePlayerTimerCancel,
      );
      expect(
        container.read(sleepTimerNotifierProvider).enabled,
        isFalse,
        reason: '取消自定义时间弹窗不应启动定时器',
      );

      await $.tapById(SemanticsIds.resonancePlayerTimerCustom);
      await $.waitForSemanticsId(SemanticsIds.resonancePlayerTimerConfirm);
      await $.tapById(SemanticsIds.resonancePlayerTimerConfirm);
      await $.waitUntilSemanticsIdAbsent(
        SemanticsIds.resonancePlayerTimerConfirm,
      );

      final timer = container.read(sleepTimerNotifierProvider);
      expect(timer.enabled, isTrue, reason: '确认自定义时间后应启动定时器');
      expect(timer.remainingSeconds, greaterThan(0));
      await $.waitForSemanticsId(SemanticsIds.resonancePlayerTimerStatus);
      expect(
        $.semanticsIdLabel(SemanticsIds.resonancePlayerTimerStatus),
        matches(RegExp(r'^(?:\\d+:)?\\d{2}:\\d{2}$')),
        reason: '播放设置页应显示当前倒计时',
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'resonance.play.08: device panel opens and closes without device actions',
    ($) async {
      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'resonance.play.08',
      );
      final container = context.container;
      final uid = (await _seedPlayablePlaylist($, container, count: 1)).single;
      await _startPlaylistItem($, container, uid);
      await $.tapById(SemanticsIds.resonanceMiniPlayerOpen);
      await $.waitForSemanticsId(SemanticsIds.resonancePlayerDevicePanelToggle);

      expect(
        $.semanticsIdLabel(SemanticsIds.resonancePlayerDevicePanelToggle),
        '展开设备控制',
      );
      $.expectSemanticsIdVisible(SemanticsIds.resonancePlayerDevicePanelAction);
      await $.tapById(SemanticsIds.resonancePlayerDevicePanelToggle);
      await _waitForSemanticsLabel(
        $,
        SemanticsIds.resonancePlayerDevicePanelToggle,
        '收起设备控制',
      );
      $.expectSemanticsIdAbsent(SemanticsIds.resonancePlayerDevicePanelAction);

      await $.tapById(SemanticsIds.resonancePlayerDevicePanelToggle);
      await _waitForSemanticsLabel(
        $,
        SemanticsIds.resonancePlayerDevicePanelToggle,
        '展开设备控制',
      );
      $.expectSemanticsIdVisible(SemanticsIds.resonancePlayerDevicePanelAction);
    },
    skip: skipUnlessHome,
  );
}

Future<void> _waitForSemanticsLabel(
  PatrolIntegrationTester $,
  String identifier,
  String expected,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    if ($.semanticsId(identifier).evaluate().isNotEmpty &&
        $.semanticsIdLabel(identifier) == expected) {
      return;
    }
    await $.tester.pump(const Duration(milliseconds: 100));
  }
  throw TestFailure('$identifier 未在 10 秒内变为“$expected”');
}

/// 建立真正可播放的三曲列表。WAV 由设备端测试进程生成，路径可被 just_audio 直接读取。
Future<List<String>> _seedPlayablePlaylist(
  PatrolIntegrationTester $,
  ProviderContainer container, {
  int count = 3,
}) async {
  await container.read(playerStateNotifierProvider.notifier).clearPlaylist();
  final dir = await MediaFixtures.createDir();
  final importDirectory =
      container.read(fileManagerProvider).getImportDirectory();
  await Directory(importDirectory).create(recursive: true);
  final paths = <String>[];
  for (var i = 0; i < count; i++) {
    final name = 'resonance_play_${DateTime.now().microsecondsSinceEpoch}_$i';
    final temporaryPath = await MediaFixtures.writeWav(
      dir,
      name: name,
      // 首次进入完整播放器的 UI 导航在低性能真机上可能超过 20 秒；素材必须
      // 足够长，避免测试点击「下一首」前就先收到曲终自动推进。
      duration: const Duration(minutes: 2),
    );
    // MediaPathResolver 会把用户根目录外的路径降级为 basename，再从 imports
    // 目录解析；因此不能直接把系统临时目录的 fixture 写进 DB，必须先复制到
    // 当前测试用户的导入目录，和真实导入后的媒体路径保持一致。
    final stored = File('$importDirectory/$name.wav');
    await File(temporaryPath).copy(stored.path);
    paths.add(stored.path);
  }
  final uids = await PlaylistSeed.seed(
    container,
    count: count,
    filePaths: paths,
  );
  await $.tester.pump(const Duration(milliseconds: 200));
  return uids;
}

/// 先切到另一项，再从 UI 同路径的 notifier 选择目标，保证目标真的会 setSource 并起播。
Future<void> _startPlaylistItem(
  PatrolIntegrationTester $,
  ProviderContainer container,
  String uid,
) async {
  final notifier = container.read(playerStateNotifierProvider.notifier);
  expect(
    notifier.isSessionPlaybackEnabled,
    isTrue,
    reason: '测试前置：Patrol 测试用户必须完成播放器会话初始化',
  );
  // 正常用户先从音声列表起播，playAllEntry 已完成 initialize；本用例直接预置
  // 纯内存播放列表，需补上同一前置，否则 setSource 会访问未初始化的 audioHandler。
  await container
      .read(audioPlayerServiceProvider)
      .initialize()
      .timeout(
        const Duration(seconds: 20),
        onTimeout:
            () =>
                throw TestFailure(
                  '测试前置：AudioPlayerService.initialize() 超过 20 秒未完成；'
                  '此时尚未执行主页“共鸣”入口点击',
                ),
      );
  final playlistService = container.read(playlistServiceProvider);
  final items = playlistService.currentPlaylist.items;
  final targetIndex = items.indexWhere((item) => item.uid == uid);
  expect(targetIndex, greaterThanOrEqualTo(0), reason: '目标曲目必须在播放列表中');

  final currentUid = playlistService.currentPlaylist.currentItem?.uid;
  if (currentUid == uid && items.length > 1) {
    final pivot = items[(targetIndex + 1) % items.length].uid;
    playlistService.playItem(pivot);
    await $.tester.pump(const Duration(milliseconds: 100));
  }
  await notifier
      .playPlaylistItem(uid)
      .timeout(
        const Duration(seconds: 20),
        onTimeout:
            () =>
                throw TestFailure(
                  '测试前置：playPlaylistItem() 超过 20 秒未完成；'
                  '此时尚未执行主页“共鸣”入口点击',
                ),
      );
  await ResonanceActions.waitForPlayer(
    $,
    container,
    entryUid: uid,
    isPlaying: true,
    reason: '测试前置：目标曲目未能开始播放',
  );
}

/// [PlayerStateNotifier] 启动时会异步恢复持久化播放模式。若直接设内存状态，
/// 恢复任务可能随后覆盖它（尤其会把列表改成随机顺序），使模式分支测试不确定。
Future<void> _setRepeatModeForTest(
  PatrolIntegrationTester $,
  ProviderContainer container,
  RepeatMode mode,
) async {
  // 此时 notifier 已由 PlaylistSeed 初始化；留出恢复任务完成的帧窗口。
  await $.tester.pump(const Duration(seconds: 1));
  await PlaySettingsStorage().setRepeatMode(mode);
  final playlistService = container.read(playlistServiceProvider);
  playlistService.setRepeatMode(mode);
  await $.tester.pump(const Duration(milliseconds: 100));
  expect(playlistService.currentPlaylist.repeatMode, mode);
}
