import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/data/seeds/resonance_seed.dart';
import '../support/media_fixtures.dart';
import '../support/patrol_extensions.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/semantics_ids.dart';

/// 阶段四 I 组：资源导入。
///
/// **系统文件选择器被替换掉了**，见 [fakeImportOverride]：`ImportService` 里只有
/// `pickFiles` / `pickZipFile` 两个方法碰 FilePicker，覆盖它们就摘掉了唯一一处
/// 原生弹窗。其余全是真的——预览分析、时长探测、复制落盘、写库一个都没绕过。
///
/// 素材是运行时生成的（[MediaFixtures]），仓库里不放二进制。
///
/// 不覆盖 ZIP 与视频导入：前者要现场构造压缩包且分支多，后者要真视频加原生转码。
/// 见 `Patrol回归测试实施指南.md` 阶段四待办。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  /// 从共振页走到导入页的来源选择步骤。
  ///
  /// 导入入口先弹说明书，确认后才 push 导入页，这是真实的产品前置。
  Future<void> openImportSource(PatrolIntegrationTester $) async {
    await $.tapById(SemanticsIds.homeMenuResonance);
    await $.tapById(SemanticsIds.resonanceImportEntry);
    await $.tapById(SemanticsIds.resonanceImportInstructionConfirm);
    await $.waitForSemanticsId(SemanticsIds.resonanceImportSourceFiles);
  }

  patrolTest(
    'I1: file preview classifies picked files and enables confirm',
    ($) async {
      final dir = await MediaFixtures.createDir();
      final audio = await MediaFixtures.writeWav(dir, name: 'patrol_audio_a');
      // 封面故意与音频不同名：同名会被自动匹配掉，就走不到手动匹配页了。
      final cover = await MediaFixtures.writePng(dir, name: 'patrol_cover_x');

      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'import.preview.01',
        overrides: PatrolOverrides.importFiles([audio, cover]),
      );
      final container = context.container;
      context.addCleanup(() => ResonanceSeed.clear(container));
      await ResonanceSeed.clear(container);

      await openImportSource($);
      await $.tapById(SemanticsIds.resonanceImportSourceFiles);

      // 预览页出现即说明假 picker 的返回值被真实的分析流程接住了
      await $.waitForSemanticsId(SemanticsIds.resonanceImportConfirm);

      // 分类正确：wav 认成音频，png 认成封面。这是预览页的核心职责。
      expect(find.text('patrol_audio_a.wav'), findsOneWidget);
      expect(find.text('patrol_cover_x.png'), findsOneWidget);
      expect(find.text('音频'), findsOneWidget);
      expect(find.text('封面'), findsOneWidget);

      // 有选中的媒体时才允许开始导入
      $.expectSemanticsIdEnabled(
        SemanticsIds.resonanceImportConfirm,
        enabled: true,
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'I2: confirming the import persists entries with probed duration',
    ($) async {
      final dir = await MediaFixtures.createDir();
      final first = await MediaFixtures.writeWav(dir, name: 'patrol_audio_a');
      final second = await MediaFixtures.writeWav(dir, name: 'patrol_audio_b');

      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'import.persist.02',
        overrides: PatrolOverrides.importFiles([first, second]),
      );
      final container = context.container;
      context.addCleanup(() => ResonanceSeed.clear(container));
      await ResonanceSeed.clear(container);

      await openImportSource($);
      await $.tapById(SemanticsIds.resonanceImportSourceFiles);
      await $.tapById(SemanticsIds.resonanceImportConfirm);

      // 没有封面要匹配，直接落到结果页
      await $.waitForSemanticsId(SemanticsIds.resonanceImportFinish);

      final entries =
          await container.read(resonanceRepositoryProvider).getAllEntries();
      expect(entries, hasLength(2));
      expect(entries.map((entry) => entry.title).toSet(), {
        'patrol_audio_a',
        'patrol_audio_b',
      });

      for (final entry in entries) {
        // 文件被复制进了应用的导入目录，而不是仍然指向临时目录
        expect(
          File(entry.filePath).existsSync(),
          isTrue,
          reason: '${entry.title} 的文件应已落盘',
        );
        expect(entry.filePath, isNot(startsWith(dir.path)));

        // 时长来自真实解码探测，为 0 说明 fixture 没被解开
        expect(
          entry.durationMs,
          greaterThan(0),
          reason: '${entry.title} 应探测出时长',
        );
      }
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'I3: manual cover matching assigns the cover to the chosen entry',
    ($) async {
      final dir = await MediaFixtures.createDir();
      final audio = await MediaFixtures.writeWav(dir, name: 'patrol_audio_a');
      final other = await MediaFixtures.writeWav(dir, name: 'patrol_audio_b');
      final cover = await MediaFixtures.writePng(dir, name: 'patrol_cover_x');

      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'import.cover-match.03',
        overrides: PatrolOverrides.importFiles([audio, other, cover]),
      );
      final container = context.container;
      context.addCleanup(() => ResonanceSeed.clear(container));
      await ResonanceSeed.clear(container);

      await openImportSource($);
      await $.tapById(SemanticsIds.resonanceImportSourceFiles);
      await $.tapById(SemanticsIds.resonanceImportConfirm);

      // 有未被自动匹配的图片时，导入完成后进的是封面匹配页而不是结果页
      await $.waitForSemanticsId(SemanticsIds.resonanceImportCoverConfirm);

      // 封面锚点的后缀是暂存后的绝对路径，写不死，只能从状态里回读
      final importState = container.read(importProgressNotifierProvider);
      expect(importState.coverImages, hasLength(1));
      final coverId = importState.coverImages.single.id;

      final targetEntry = importState.importedEntries.firstWhere(
        (entry) => entry.title == 'patrol_audio_a',
      );

      await $.tapById(SemanticsIds.resonanceImportCoverItemFor(coverId));

      // 进入音频选择页，勾一条再返回
      final targetId = SemanticsIds.resonanceImportCoverMediaItemFor(
        targetEntry.entryId,
      );
      await $.tapById(targetId);
      $.expectSemanticsIdChecked(targetId, checked: true);
      await $.tapById(SemanticsIds.resonanceImportCoverMediaConfirm);

      // 回到网格，该封面应显示为已匹配
      await $.waitForSemanticsId(SemanticsIds.resonanceImportCoverConfirm);
      $.expectSemanticsIdChecked(
        SemanticsIds.resonanceImportCoverItemFor(coverId),
        checked: true,
      );

      await $.tapById(SemanticsIds.resonanceImportCoverConfirm);
      await $.waitForSemanticsId(SemanticsIds.resonanceImportFinish);

      // --- 匹配结果真的写进了库 ---
      final repository = container.read(resonanceRepositoryProvider);
      final matched = await repository.getEntry(targetEntry.entryId);
      expect(matched, isNotNull);
      expect(matched!.coverPath, isNotNull);
      expect(File(matched.coverPath!).existsSync(), isTrue);

      // 没被选中的那条不应被连带写上封面
      final entries = await repository.getAllEntries();
      final untouched = entries.firstWhere(
        (entry) => entry.title == 'patrol_audio_b',
      );
      expect(untouched.coverPath, isNull);
    },
    skip: skipUnlessHome,
  );
}
