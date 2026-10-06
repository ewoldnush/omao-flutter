import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_mode.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../application/providers/import_providers.dart';
import '../widgets/import_instruction_sheet.dart';
import 'import/import_preview_view.dart';
import 'import/import_result_view.dart';
import 'import/import_select_cover_view.dart';
import 'import/import_select_media_view.dart';
import 'import/import_shared_widgets.dart';
import 'import/import_source_view.dart';

/// Returns true only when the destructive left action is chosen.
Future<bool> showImportCancelConfirmation(BuildContext context) async {
  final confirmed = await showOmaoConfirmDialog(
    context,
    title: '取消导入？',
    message: '当前正在导入的文件将停止处理并清理，本次导入不会保存。',
    cancelLabel: '取消导入',
    confirmLabel: '继续导入',
    cancelSemanticsIdentifier: 'resonance.import.cancel-confirm',
    confirmSemanticsIdentifier: 'resonance.import.cancel-dismiss',
  );
  return confirmed == false;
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

  void _clearZipPassword() {
    _passwordController.clear();
    if (_useZipPassword) {
      setState(() => _useZipPassword = false);
    }
  }

  Future<void> _confirmCancelImport() async {
    final shouldCancel = await showImportCancelConfirmation(context);
    if (shouldCancel && mounted) {
      await ref.read(importProgressNotifierProvider.notifier).cancelImport();
    }
  }

  void _openMediaSearch() {
    setState(() => _showMediaSearchBar = true);
  }

  @override
  Widget build(BuildContext context) {
    final importState = ref.watch(importProgressNotifierProvider);
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final appearanceMode = ref.watch(appAppearanceProvider);
    final playerTokens = AppearanceTokenCatalog.player(appearanceMode);
    final isDark = appearanceMode.isDark;

    return Scaffold(
      backgroundColor: playerTokens.scaffoldBackground,
      extendBodyBehindAppBar: true,
      body: Stack(
        children: [
          Container(
            height: 300,
            decoration: BoxDecoration(
              gradient:
                  isDark
                      ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          playerTokens.pageBackgroundGradientTop,
                          playerTokens.pageBackgroundGradientBottom,
                        ],
                      )
                      : AppColors.headerGradient,
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                _buildAppBar(context, importState, isDark: isDark),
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
                        if (importState.error != null &&
                            !((importState.preview?.requiresZipPassword ??
                                    false) &&
                                (importState.error == '请输入压缩包密码' ||
                                    importState.error == '密码错误，请重新输入')))
                          ImportErrorBanner(message: importState.error!),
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
                            child: _buildBody(
                              importState,
                              keyboardVisible: keyboardVisible,
                            ),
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

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    ImportState importState, {
    required bool isDark,
  }) {
    final isCoverPhase =
        importState.status == ImportStatus.coverMatching ||
        importState.status == ImportStatus.coverMatchMedia;
    final isMediaSelect =
        importState.status == ImportStatus.coverMatchMedia &&
        importState.activeCoverMatchId != null;
    final title = isCoverPhase ? '封面匹配' : '资源导入';
    const titleColor = Colors.white;
    final onBack =
        importState.status == ImportStatus.coverMatchMedia
            ? () {
              _resetMediaSearch();
              ref
                  .read(importProgressNotifierProvider.notifier)
                  .backFromCoverMediaSelection();
            }
            : null;

    if (_showMediaSearchBar && isMediaSelect) {
      return OmaoAppBar(
        primary: false,
        titleWidget: _buildSearchField(),
        backStyle: OmaoBackStyle.white,
        onBack: _resetMediaSearch,
        actions: [_buildSearchCancelAction()],
      );
    }

    return OmaoAppBar(
      primary: false,
      titleWidget: Semantics(
        header: true,
        label: title,
        identifier: 'resonance.import.top-bar',
        child: Text(title),
      ),
      backStyle: OmaoBackStyle.white,
      onBack: onBack,
      titleTextStyle: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: titleColor,
      ),
      foregroundColor: titleColor,
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 20),
          child: Semantics(
            button: true,
            label: '帮助',
            identifier: 'resonance.import.help',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap:
                  isMediaSelect
                      ? _openMediaSearch
                      : () => ImportInstructionSheet.show(context),
              child: AppIcons.asset(AppIcons.buttonHelp, width: 40, height: 40),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchField() {
    final hasQuery = _mediaSearchController.text.isNotEmpty;

    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          AppIcons.icon(AppIcons.search01, size: 20, color: Colors.white),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _mediaSearchController,
              autofocus: true,
              style: const TextStyle(fontSize: 15, color: Colors.white),
              cursorColor: Colors.white,
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '搜索文件中的音频',
                hintStyle: TextStyle(fontSize: 15, color: Color(0xCCFFFFFF)),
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
    );
  }

  Widget _buildSearchCancelAction() {
    return Padding(
      padding: const EdgeInsets.only(right: 20),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _resetMediaSearch,
        child: const SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: Text(
              '取消',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ImportState importState, {bool keyboardVisible = false}) {
    if (importState.status == ImportStatus.done && importState.result != null) {
      return ImportResultView(
        result: importState.result!,
        showCoverMatchEntry: importState.showCoverMatchEntryOnResult,
        onOpenCoverMatching:
            () =>
                ref
                    .read(importProgressNotifierProvider.notifier)
                    .reopenCoverMatching(),
        onImportAgain: () async {
          _clearZipPassword();
          await ref
              .read(importProgressNotifierProvider.notifier)
              .finishImportSession();
        },
        onFinish: () async {
          _clearZipPassword();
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
      return ImportSelectMediaView(
        state: importState,
        coverId: importState.activeCoverMatchId!,
        searchQuery: _mediaSearchController.text,
        onToggle:
            (entryId) => ref
                .read(importProgressNotifierProvider.notifier)
                .toggleCoverMediaSelection(entryId),
        onConfirm: () {
          _resetMediaSearch();
          ref
              .read(importProgressNotifierProvider.notifier)
              .confirmCoverMediaSelection();
        },
      );
    }

    if (importState.status == ImportStatus.coverMatching) {
      return ImportSelectCoverView(
        state: importState,
        onSkip:
            () =>
                ref
                    .read(importProgressNotifierProvider.notifier)
                    .skipCoverMatching(),
        onOpenCover: (coverId) {
          _resetMediaSearch();
          ref
              .read(importProgressNotifierProvider.notifier)
              .openCoverMediaSelection(coverId);
        },
        onConfirm:
            () =>
                ref
                    .read(importProgressNotifierProvider.notifier)
                    .confirmCoverMatching(),
      );
    }

    if (importState.preview != null) {
      return ImportPreviewView(
        state: importState,
        keyboardVisible: keyboardVisible,
        onReselect: () async {
          _clearZipPassword();
          await ref.read(importProgressNotifierProvider.notifier).reset();
        },
        onImport: () {
          FocusManager.instance.primaryFocus?.unfocus();
          ref.read(importProgressNotifierProvider.notifier).importSelected();
        },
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
        passwordController: _passwordController,
        onZipPasswordChanged:
            (password) => ref
                .read(importProgressNotifierProvider.notifier)
                .setZipPassword(password),
        onCancel: () => _confirmCancelImport(),
      );
    }

    return ImportSourceView(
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
          (zipPassword) => ref
              .read(importProgressNotifierProvider.notifier)
              .pickZipForPreview(zipPassword: zipPassword),
    );
  }
}
