import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../application/models/import_cover_match.dart';
import '../../application/models/import_preview.dart';
import '../../application/providers/import_providers.dart';
import '../../domain/models/import_result.dart';
import '../widgets/import_instruction_sheet.dart';

/// 封面匹配相关图标（assets/figma/import/）。
abstract final class ImportCoverIcons {
  static const select = 'assets/figma/import/icon_import_cover_select.png';
  static const selectNo = 'assets/figma/import/icon_import_cover_select_no.png';
  static const selected = 'assets/figma/import/icon_import_cover_selected.png';
}

class ImportScreen extends ConsumerStatefulWidget {
  const ImportScreen({super.key});

  @override
  ConsumerState<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends ConsumerState<ImportScreen> {
  final _passwordController = TextEditingController();
  final _mediaSearchController = TextEditingController();
  bool _useZipPassword = false;
  bool _showMediaSearchBar = false;

  @override
  void initState() {
    super.initState();
    _mediaSearchController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _passwordController.dispose();
    _mediaSearchController.dispose();
    super.dispose();
  }

  void _resetMediaSearch() {
    _mediaSearchController.clear();
    if (_showMediaSearchBar) {
      setState(() => _showMediaSearchBar = false);
    }
  }

  void _openMediaSearch() {
    setState(() => _showMediaSearchBar = true);
  }

  @override
  Widget build(BuildContext context) {
    final importState = ref.watch(importProgressNotifierProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          Container(
            height: 300,
            decoration: const BoxDecoration(gradient: AppColors.headerGradient),
          ),
          SafeArea(
            child: Column(
              children: [
                _buildHeader(context, importState),
                Expanded(
                  child: Container(
                    width: double.infinity,
                    decoration: const BoxDecoration(
                      color: AppColors.listBackground,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(30),
                      ),
                    ),
                    child: Column(
                      children: [
                        if (importState.error != null)
                          _ErrorBanner(message: importState.error!),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            layoutBuilder: (currentChild, previousChildren) {
                              return Stack(
                                alignment: Alignment.topCenter,
                                children: [
                                  ...previousChildren,
                                  if (currentChild != null) currentChild,
                                ],
                              );
                            },
                            child: _buildBody(importState),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ImportState importState) {
    final isMediaSelect =
        importState.status == ImportStatus.coverMatchMedia &&
        importState.activeCoverMatchId != null;
    final showSearch = isMediaSelect && _showMediaSearchBar;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: SizeTransition(
            sizeFactor: animation,
            axisAlignment: -1,
            child: child,
          ),
        );
      },
      child:
          showSearch
              ? _buildSearchView(
                key: const ValueKey('media-search-bar'),
              )
              : _buildTopBar(
                context,
                importState,
                key: const ValueKey('import-top-bar'),
              ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    ImportState importState, {
    Key? key,
  }) {
    final isCoverPhase =
        importState.status == ImportStatus.coverMatching ||
        importState.status == ImportStatus.coverMatchMedia;
    final isMediaSelect =
        importState.status == ImportStatus.coverMatchMedia &&
        importState.activeCoverMatchId != null;
    final title = isCoverPhase ? '封面匹配' : '资源导入';
    final onBack =
        importState.status == ImportStatus.coverMatchMedia
            ? () {
              _resetMediaSearch();
              ref
                  .read(importProgressNotifierProvider.notifier)
                  .backFromCoverMediaSelection();
            }
            : null;

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 18),
      child: Row(
        children: [
          OmaoBackButton(onTap: onBack),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          _buildCircleButton(
            iconWidget: AppIcons.icon(AppIcons.search01, size: 24),
            onPressed:
                isMediaSelect
                    ? _openMediaSearch
                    : () => ImportInstructionSheet.show(context),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchView({Key? key}) {
    final hasQuery = _mediaSearchController.text.isNotEmpty;

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 18),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(22),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  AppIcons.icon(
                    AppIcons.search01,
                    size: 20,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _mediaSearchController,
                      autofocus: true,
                      style: const TextStyle(
                        fontSize: 15,
                        color: Colors.white,
                      ),
                      cursorColor: Colors.white,
                      decoration: const InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: '搜索文件中的音频',
                        hintStyle: TextStyle(
                          fontSize: 15,
                          color: Color(0xCCFFFFFF),
                        ),
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  if (hasQuery)
                    GestureDetector(
                      onTap: _mediaSearchController.clear,
                      child: AppIcons.icon(
                        AppIcons.importSearchDelete,
                        size: 18,
                        color: Colors.white,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: _resetMediaSearch,
            child: const Text(
              '取消',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCircleButton({
    required Widget iconWidget,
    required VoidCallback onPressed,
  }) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.68),
        shape: BoxShape.circle,
      ),
      child: IconButton(onPressed: onPressed, icon: iconWidget),
    );
  }

  Widget _buildBody(ImportState importState) {
    if (importState.status == ImportStatus.done && importState.result != null) {
      return _ImportResultView(
        result: importState.result!,
        showCoverMatchEntry: importState.showCoverMatchEntryOnResult,
        onOpenCoverMatching:
            () => ref
                .read(importProgressNotifierProvider.notifier)
                .reopenCoverMatching(),
        onImportAgain:
            () => ref
                .read(importProgressNotifierProvider.notifier)
                .finishImportSession(),
        onFinish: () async {
          await ref
              .read(importProgressNotifierProvider.notifier)
              .finishImportSession();
          if (mounted) {
            context.pop();
          }
        },
      );
    }

    if (importState.status == ImportStatus.coverMatchMedia &&
        importState.activeCoverMatchId != null) {
      return _ImportSelectMediaView(
        state: importState,
        coverId: importState.activeCoverMatchId!,
        searchQuery: _mediaSearchController.text,
        onToggle:
            (entryId) => ref
                .read(importProgressNotifierProvider.notifier)
                .toggleCoverMediaSelection(entryId),
        onConfirm:
            () {
              _resetMediaSearch();
              ref
                  .read(importProgressNotifierProvider.notifier)
                  .confirmCoverMediaSelection();
            },
      );
    }

    if (importState.status == ImportStatus.coverMatching) {
      return _ImportSelectCoverView(
        state: importState,
        onSkip:
            () => ref
                .read(importProgressNotifierProvider.notifier)
                .skipCoverMatching(),
        onOpenCover:
            (coverId) {
              _resetMediaSearch();
              ref
                  .read(importProgressNotifierProvider.notifier)
                  .openCoverMediaSelection(coverId);
            },
        onConfirm:
            () => ref
                .read(importProgressNotifierProvider.notifier)
                .confirmCoverMatching(),
      );
    }

    if (importState.preview != null) {
      return _ImportPreviewView(
        state: importState,
        onReselect: () async {
          await ref.read(importProgressNotifierProvider.notifier).reset();
        },
        onImport:
            () =>
                ref
                    .read(importProgressNotifierProvider.notifier)
                    .importSelected(),
        onToggle:
            (path) => ref
                .read(importProgressNotifierProvider.notifier)
                .togglePreviewSelection(path),
        onSelectAll:
            () => ref.read(importProgressNotifierProvider.notifier).selectAll(),
        onInvertSelection:
            () =>
                ref
                    .read(importProgressNotifierProvider.notifier)
                    .invertSelection(),
      );
    }

    return _ImportSourceView(
      isPicking: importState.status == ImportStatus.picking,
      isImporting: importState.status == ImportStatus.importing,
      useZipPassword: _useZipPassword,
      passwordController: _passwordController,
      onPasswordToggle: (value) => setState(() => _useZipPassword = value),
      onPickFiles:
          () =>
              ref
                  .read(importProgressNotifierProvider.notifier)
                  .pickFilesForPreview(),
      onPickZip:
          () => ref
              .read(importProgressNotifierProvider.notifier)
              .pickZipForPreview(
                zipPassword:
                    _useZipPassword ? _passwordController.text.trim() : null,
              ),
    );
  }
}

/// 选择导入来源页面，文件导入、压缩包导入，zip密码
class _ImportSourceView extends StatelessWidget {
  const _ImportSourceView({
    required this.isPicking,
    required this.isImporting,
    required this.useZipPassword,
    required this.passwordController,
    required this.onPasswordToggle,
    required this.onPickFiles,
    required this.onPickZip,
  });

  final bool isPicking;
  final bool isImporting;
  final bool useZipPassword;
  final TextEditingController passwordController;
  final ValueChanged<bool> onPasswordToggle;
  final VoidCallback onPickFiles;
  final VoidCallback onPickZip;

  @override
  Widget build(BuildContext context) {
    final busy = isPicking || isImporting;

    return SingleChildScrollView(
      key: const ValueKey('source'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '选择导入来源',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '支持音频、视频、字幕、封面、台本和 ZIP 压缩包。视频会自动提取音频后保存。',
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 22),
          _SourceCard(
            iconWidget: AppIcons.icon(
              AppIcons.archiveFile,
              size: 24,
              color: AppColors.primary,
            ),
            title: '文件导入',
            subtitle: '从同一级目录选择音频、视频和关联资源',
            onTap: busy ? null : onPickFiles,
          ),
          const SizedBox(height: 14),
          _SourceCard(
            iconWidget: AppIcons.icon(
              AppIcons.archive,
              size: 24,
              color: AppColors.primary,
            ),
            title: '压缩包导入',
            subtitle: '先预览 ZIP 内容，再选择要导入的文件',
            onTap: busy ? null : onPickZip,
          ),
          const SizedBox(height: 18),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE5E0EC)),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  value: useZipPassword,
                  onChanged: busy ? null : onPasswordToggle,
                  activeThumbColor: AppColors.primary,
                  title: const Text(
                    'ZIP 密码',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text('加密压缩包可先输入密码后再预览'),
                ),
                if (useZipPassword)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                    child: TextField(
                      controller: passwordController,
                      obscureText: true,
                      decoration: InputDecoration(
                        hintText: '输入压缩包密码',
                        filled: true,
                        fillColor: const Color(0xFFF6F2FB),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (busy) ...[
            const SizedBox(height: 24),
            const Center(
              child: Column(
                children: [
                  CircularProgressIndicator(color: AppColors.primary),
                  SizedBox(height: 12),
                  Text(
                    '正在读取文件...',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// zip文件预览界面+选择列表
class _ImportPreviewView extends StatelessWidget {
  const _ImportPreviewView({
    required this.state,
    required this.onReselect,
    required this.onImport,
    required this.onToggle,
    required this.onSelectAll,
    required this.onInvertSelection,
  });

  final ImportState state;
  final VoidCallback onReselect;
  final VoidCallback onImport;
  final ValueChanged<String> onToggle;
  final VoidCallback onSelectAll;
  final VoidCallback onInvertSelection;

  @override
  Widget build(BuildContext context) {
    final preview = state.preview!;
    final importing = state.status == ImportStatus.importing;

    return Column(
      key: ValueKey('preview-${preview.sourceType.name}'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      preview.sourceType == ImportSourceType.zip
                          ? 'ZIP 文件预览'
                          : '文件预览',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (!importing) ...[
                    _SelectActionChip(label: '全选', onTap: onSelectAll),
                    const SizedBox(width: 6),
                    _SelectActionChip(label: '反选', onTap: onInvertSelection),
                    const SizedBox(width: 6),
                  ],
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFE8FA),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '已选 ${preview.selectedCount}/${preview.totalSelectableCount}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '音频/视频 ${preview.selectedMediaCount} 条，资源文件会按名称自动匹配到对应条目。',
                style: const TextStyle(
                  fontSize: 14,
                  color: AppColors.textSecondary,
                ),
              ),
              if (importing) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value:
                      state.current < 0 || state.total == 0
                          ? null
                          : state.current / state.total,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(10),
                  color: AppColors.primary,
                  backgroundColor: const Color(0xFFE2D8F1),
                ),
                const SizedBox(height: 8),
                Text(
                  state.current < 0
                      ? '正在解压...'
                      : state.total == 0
                      ? '准备中...'
                      : '正在导入 ${state.current}/${state.total}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: preview.items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = preview.items[index];
              return _PreviewFileTile(
                item: item,
                enabled: !importing,
                onChanged: item.selectable ? (_) => onToggle(item.path) : null,
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: importing ? null : onReselect,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                    side: const BorderSide(color: Color(0xFFD6CCE4)),
                  ),
                  child: const Text('重新选择'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: AppColors.purpleButtonGradient,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: ElevatedButton(
                    onPressed:
                        importing || !preview.hasSelectedMedia
                            ? null
                            : onImport,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      shadowColor: Colors.transparent,
                      disabledBackgroundColor: Colors.transparent,
                      disabledForegroundColor: Colors.white70,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    child: const Text('开始导入'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 导入完成的结果页面
class _ImportResultView extends StatelessWidget {
  const _ImportResultView({
    required this.result,
    required this.showCoverMatchEntry,
    required this.onOpenCoverMatching,
    required this.onImportAgain,
    required this.onFinish,
  });

  final ImportResult result;
  final bool showCoverMatchEntry;
  final VoidCallback onOpenCoverMatching;
  final VoidCallback onImportAgain;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('result'),
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    // Container(
                    //   width: 52,
                    //   height: 52,
                    //   decoration: BoxDecoration(
                    //     color: const Color(0xFFEDE7FF),
                    //     borderRadius: BorderRadius.circular(18),
                    //   ),
                    //   child:
                    //       result.hasFailures
                    //           ? AppIcons.icon(
                    //             AppIcons.infoCircle,
                    //             size: 28,
                    //             color: AppColors.primary,
                    //           )
                    //           : AppIcons.icon(
                    //             AppIcons.circleCheck,
                    //             size: 28,
                    //             color: AppColors.primary,
                    //           ),
                    // ),
                    // const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        result.hasFailures ? '导入完成，存在部分失败' : '导入完成！',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    _ResultStatCard(
                      label: '成功',
                      value: result.succeeded.length.toString(),
                    ),
                    const SizedBox(width: 12),
                    _ResultStatCard(
                      label: '失败',
                      value: result.failed.length.toString(),
                      accent: AppColors.error,
                    ),
                  ],
                ),
                if (showCoverMatchEntry) ...[
                  const SizedBox(height: 22),
                  _SourceCard(
                    iconWidget: AppIcons.icon(
                      AppIcons.importCorver,
                      size: 24,
                      color: AppColors.primary,
                    ),
                    title: '封面匹配',
                    subtitle: '因封面命名与音频不匹配需要手动匹配音频封面',
                    onTap: onOpenCoverMatching,
                  ),
                ],
                if (result.failed.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  const Text(
                    '失败原因',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ...result.failed.map(
                    (failure) => Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xFFF0D7D7)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            failure.fileName,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            failure.reason,
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onImportAgain,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                    side: const BorderSide(color: Color(0xFFD6CCE4)),
                  ),
                  child: const Text('继续导入'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: AppColors.purpleButtonGradient,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: ElevatedButton(
                    onPressed: onFinish,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      shadowColor: Colors.transparent,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    child: const Text('返回全部'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ImportSelectCoverView extends StatelessWidget {
  const _ImportSelectCoverView({
    required this.state,
    required this.onSkip,
    required this.onOpenCover,
    required this.onConfirm,
  });

  final ImportState state;
  final VoidCallback onSkip;
  final ValueChanged<String> onOpenCover;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('cover-match'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: GestureDetector(
                  onTap: onSkip,
                  child: const Text(
                    '跳过匹配',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '封面匹配',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '已检测到以下文件为图片格式，请选择匹配对应音频',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1,
            ),
            itemCount: state.coverImages.length,
            itemBuilder: (context, index) {
              final image = state.coverImages[index];
              final matched = state.isCoverMatched(image.id);
              return _CoverGridTile(
                imagePath: image.path,
                matched: matched,
                onTap: () => onOpenCover(image.id),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: _ImportGradientButton(
            label: '确定匹配',
            onPressed: onConfirm,
          ),
        ),
      ],
    );
  }
}

class _CoverGridTile extends StatelessWidget {
  const _CoverGridTile({
    required this.imagePath,
    required this.matched,
    required this.onTap,
  });

  final String imagePath;
  final bool matched;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              File(imagePath),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const ColoredBox(
                color: Color(0xFFF1EBFA),
                child: Icon(Icons.broken_image_outlined, color: AppColors.textHint),
              ),
            ),
            if (matched)
              Positioned(
                top: 6,
                left: 6,
                child: Image.asset(
                  ImportCoverIcons.select,
                  width: 22,
                  height: 22,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ImportSelectMediaView extends StatelessWidget {
  const _ImportSelectMediaView({
    required this.state,
    required this.coverId,
    required this.searchQuery,
    required this.onToggle,
    required this.onConfirm,
  });

  final ImportState state;
  final String coverId;
  final String searchQuery;
  final ValueChanged<int> onToggle;
  final VoidCallback onConfirm;

  List<ImportCoverMatchEntry> _filteredEntries() {
    final query = searchQuery.trim();
    if (query.isEmpty) {
      return state.importedEntries;
    }
    return state.importedEntries
        .where((entry) => entry.title.contains(query))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final selectedIds = state.selectedEntryIdsForCover(coverId);
    final entries = _filteredEntries();

    return Column(
      key: ValueKey('cover-media-$coverId'),
      children: [
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            itemCount: entries.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final entry = entries[index];
              final claimedElsewhere = state.isEntryClaimedByOtherCover(
                entry.entryId,
                coverId,
              );
              final selected = selectedIds.contains(entry.entryId);

              return _CoverMediaTile(
                title: entry.title,
                artist: entry.displayArtist,
                claimedElsewhere: claimedElsewhere,
                selected: selected,
                onTap:
                    claimedElsewhere ? null : () => onToggle(entry.entryId),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: _ImportGradientButton(
            label: '确定并返回上一级',
            onPressed: onConfirm,
          ),
        ),
      ],
    );
  }
}

class _CoverMediaTile extends StatelessWidget {
  const _CoverMediaTile({
    required this.title,
    required this.artist,
    required this.claimedElsewhere,
    required this.selected,
    this.onTap,
  });

  final String title;
  final String artist;
  final bool claimedElsewhere;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textColor =
        claimedElsewhere ? AppColors.textHint : AppColors.textPrimary;
    final subtitleColor =
        claimedElsewhere ? AppColors.textHint : AppColors.textSecondary;

    final iconAsset =
        claimedElsewhere
            ? ImportCoverIcons.selected
            : selected
            ? ImportCoverIcons.select
            : ImportCoverIcons.selectNo;

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Image.asset(iconAsset, width: 24, height: 24),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: subtitleColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportGradientButton extends StatelessWidget {
  const _ImportGradientButton({
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: AppColors.purpleButtonGradient,
        borderRadius: BorderRadius.circular(18),
      ),
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          shadowColor: Colors.transparent,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

/// 文件导入或者压缩包导入布局
class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.iconWidget,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Widget iconWidget;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFF1EBFA),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: iconWidget,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              AppIcons.icon(
                AppIcons.importArrow,
                size: 22,
                color: AppColors.textHint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// zip预览列表item 布局
class _PreviewFileTile extends StatelessWidget {
  const _PreviewFileTile({
    required this.item,
    required this.enabled,
    this.onChanged,
  });

  final ImportPreviewItem item;
  final bool enabled;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: CheckboxListTile(
        value: item.selectable ? item.selected : false,
        onChanged: enabled ? onChanged : null,
        controlAffinity: ListTileControlAffinity.leading,
        activeColor: AppColors.primary,
        title: Text(
          item.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: item.selectable ? AppColors.textPrimary : AppColors.textHint,
          ),
        ),
        subtitle: Text(
          item.matchedTo != null
              ? '${_typeLabel(item.type)} → ${item.matchedTo}'
              : _typeLabel(item.type),
          style: const TextStyle(color: AppColors.textSecondary),
        ),
      ),
    );
  }

  static String _typeLabel(ImportPreviewItemType type) {
    switch (type) {
      case ImportPreviewItemType.audio:
        return '音频';
      case ImportPreviewItemType.video:
        return '视频，导入后会提取音频';
      case ImportPreviewItemType.subtitle:
        return '字幕';
      case ImportPreviewItemType.cover:
        return '封面';
      case ImportPreviewItemType.script:
        return '台本';
      case ImportPreviewItemType.signal:
        return '蓝牙信号';
      case ImportPreviewItemType.unsupported:
        return '暂不支持的文件类型';
    }
  }
}

/// 结果页面的 成功或失败布局
class _ResultStatCard extends StatelessWidget {
  const _ResultStatCard({
    required this.label,
    required this.value,
    this.accent = AppColors.primary,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(color: AppColors.textSecondary)),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F0),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFF4C7C3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: AppColors.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
                color: AppColors.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 全选或者反选按钮布局
class _SelectActionChip extends StatelessWidget {
  const _SelectActionChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFD6CCE4)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
