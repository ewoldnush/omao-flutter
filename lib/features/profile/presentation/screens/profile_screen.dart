import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/error/omao_exception.dart';
import '../../../../core/router/route_names.dart';
import '../../../../core/storage/app_storage.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_mode.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../../resonance/application/providers/resonance_providers.dart';
import '../../../resonance/application/services/export_service.dart';
import '../../../resonance/presentation/widgets/audio_entry_action_sheet.dart';
import '../../application/providers/profile_providers.dart';
import '../../application/services/app_update_coordinator.dart';
import '../../domain/models/app_version.dart';
import '../../domain/models/profile.dart';
import '../widgets/appearance_mode_dialog.dart';
import '../widgets/device_activation_dialog.dart';
import '../widgets/glowing_avatar.dart';
import '../widgets/profile_menu_item.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(profileNotifierProvider);
    final installedVersionAsync = ref.watch(installedAppVersionProvider);
    final updateUi = ref.watch(appUpdateCoordinatorProvider);
    final appearanceMode = ref.watch(appAppearanceProvider);
    final isDarkMode = appearanceMode.isDark;

    return Stack(
      children: [
        const _ProfileBackdrop(),
        SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildHeader(context, ref, profileAsync),
              const SizedBox(height: 20),
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(30),
                  ),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(30),
                        ),
                        border: const Border(
                          top: BorderSide(color: Color(0x19000000), width: 0.5),
                        ),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.white,
                            const Color(0xFFCCCCF0).withValues(alpha: 0.2),
                          ],
                          stops: const [0.0, 1.0],
                        ),
                      ),
                      child: ListView(
                        padding: const EdgeInsets.only(top: 8, bottom: 100),
                        children: [
                          ProfileMenuItem(
                            icon: Icons.security_outlined,
                            svgPath: AppIcons.accountSecurity,
                            title: '账号与安全',
                            semanticsIdentifier: 'profile.account-security',
                            showDivider: false,
                            onTap:
                                () => context.pushNamed(
                                  RouteNames.accountSecurity,
                                ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 20),
                            child: Divider(
                              height: 1,
                              thickness: 0.5,
                              color: Color(0x668988AB),
                            ),
                          ),
                          ProfileMenuItem(
                            icon: Icons.dark_mode_outlined,
                            svgPath: AppIcons.vector,
                            title: '暗色模式',
                            showDivider: false,
                            showArrow: false,
                            excludeContentSemantics: true,
                            // container: ListView 会给每个子项包一层 IndexedSemantics，
                            // 不自成节点就会被并进整行，读屏焦点框和命中区域都会放大到
                            // 整行；onTap: 内层 GestureDetector 的语义被 ExcludeSemantics
                            // 剥掉了，不在这里声明的话读屏双击无法激活开关。
                            trailing: Semantics(
                              container: true,
                              button: true,
                              checked: isDarkMode,
                              label: isDarkMode ? '暗色模式，已开启' : '暗色模式，已关闭',
                              identifier: 'profile.dark-mode',
                              onTap:
                                  () =>
                                      _toggleDarkMode(context, ref, isDarkMode),
                              child: ExcludeSemantics(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap:
                                      () => _toggleDarkMode(
                                        context,
                                        ref,
                                        isDarkMode,
                                      ),
                                  child: SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: Center(
                                      child: Image.asset(
                                        isDarkMode
                                            ? 'assets/figma/icons/icon_open.png'
                                            : 'assets/figma/icons/icon_close.png',
                                        width: 42,
                                        height: 26,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          ProfileMenuItem(
                            icon: Icons.devices_other,
                            svgPath: AppIcons.deviceLink,
                            title: '设备验证&激活',
                            semanticsIdentifier: 'profile.device-activation',
                            showDivider: false,
                            onTap: () => DeviceActivationDialog.show(context),
                          ),
                          ProfileMenuItem(
                            icon: Icons.file_download_outlined,
                            svgPath: AppIcons.exportIcon,
                            title: '一键导出本地音声',
                            showDivider: false,
                            onTap: () => _exportAll(context, ref),
                          ),
                          ProfileMenuItem(
                            icon: Icons.feedback_outlined,
                            svgPath: AppIcons.notificationSquare,
                            title: '建议反馈',
                            semanticsIdentifier: 'profile.feedback',
                            showDivider: false,
                            onTap: () => context.pushNamed(RouteNames.feedback),
                          ),
                          ProfileMenuItem(
                            icon: Icons.support_agent_outlined,
                            svgPath: AppIcons.phoneCall,
                            title: '联系我们',
                            semanticsIdentifier: 'profile.contact',
                            onTap: () => context.pushNamed(RouteNames.contact),
                            showDivider: false,
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 20),
                            child: Divider(
                              height: 1,
                              thickness: 0.5,
                              color: Color(0x668988AB),
                            ),
                          ),
                          ProfileMenuItem(
                            icon: Icons.description_outlined,
                            svgPath: AppIcons.fileEdit,
                            title: '用户协议',
                            semanticsIdentifier: 'profile.user-agreement',
                            showDivider: false,
                            onTap:
                                () =>
                                    context.pushNamed(RouteNames.userAgreement),
                          ),
                          ProfileMenuItem(
                            icon: Icons.privacy_tip_outlined,
                            svgPath: AppIcons.fileEye,
                            title: '隐私政策',
                            semanticsIdentifier: 'profile.privacy-policy',
                            showDivider: false,
                            onTap:
                                () =>
                                    context.pushNamed(RouteNames.privacyPolicy),
                          ),
                          ProfileMenuItem(
                            icon: Icons.info_outline,
                            svgPath: AppIcons.infoCircle,
                            title: 'app信息和备案信息',
                            semanticsIdentifier: 'profile.app-info',
                            showDivider: false,
                            onTap: () => context.pushNamed(RouteNames.appInfo),
                          ),
                          ProfileMenuItem(
                            icon: Icons.system_update_outlined,
                            svgPath: AppIcons.send01,
                            title: '版本信息&检查更新',
                            semanticsIdentifier: 'profile.check-update',
                            trailing: _buildVersionTrailing(
                              installedVersionAsync,
                              updateUi.hasUpdateAvailable,
                            ),
                            showDivider: false,
                            onTap:
                                updateUi.isManualChecking
                                    ? null
                                    : () => _checkAppUpdate(context, ref),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 切换暗色模式：写 prefs → 弹框提示 → 已适配页面通过 Provider 自动 rebuild。
  Future<void> _toggleDarkMode(
    BuildContext context,
    WidgetRef ref,
    bool isDarkMode,
  ) async {
    final nextMode =
        isDarkMode ? AppAppearanceMode.light : AppAppearanceMode.dark;
    await ref.read(appAppearanceProvider.notifier).setMode(nextMode);
    if (!context.mounted) return;
    // 2. 读取本地标记，判断是否已经弹过该弹框
    final isFirst = AppStorage.getFirstDark();
    await AppStorage.saveDark(!isDarkMode);
    if (!context.mounted) return;
    if (await isFirst) return; // 已经弹过，本次不再弹
    if (!context.mounted) return;
    await showAppearanceModeChangedDialog(
      context,
      isDarkEnabled: nextMode.isDark,
    );
    await AppStorage.saveFirstDark(true);
  }

  Widget _buildHeader(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<Profile> profileAsync,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Semantics(
              button: true,
              label: '编辑个人资料',
              identifier: 'profile.header.edit',
              child: ExcludeSemantics(
                child: GestureDetector(
                  onTap: () => context.pushNamed(RouteNames.profileEdit),
                  child: Row(
                    children: [
                      Text(
                        profileAsync.whenOrNull(
                              data: (p) {
                                final nickname = p.nickname?.trim();
                                return nickname == null || nickname.isEmpty
                                    ? '未设置昵称'
                                    : nickname;
                              },
                            ) ??
                            '加载中...',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w500,
                          height: 1.0,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 4),
                      AppIcons.icon(
                        AppIcons.arrowRight,
                        size: 24,
                        color: Colors.white,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          GlowingAvatar(
            imageUrl: profileAsync.whenOrNull(data: (p) => p.avatarUrl),
            size: 80,
            semanticLabel: '编辑个人资料',
            semanticsIdentifier: 'profile.avatar',
            onTap: () => context.pushNamed(RouteNames.profileEdit),
          ),
        ],
      ),
    );
  }

  Widget _buildVersionTrailing(
    AsyncValue<AppVersion> installedVersionAsync,
    bool hasUpdateAvailable,
  ) {
    const textStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      color: Color(0xFF000000),
    );

    return installedVersionAsync.when(
      data:
          (installed) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(installed.version, style: textStyle),
              if (hasUpdateAvailable)
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(left: 4),
                  decoration: const BoxDecoration(
                    color: AppColors.unreadDot,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
    );
  }

  Future<void> _checkAppUpdate(BuildContext context, WidgetRef ref) async {
    await ref
        .read(appUpdateCoordinatorProvider.notifier)
        .runManualCheck(context);
  }

  Future<void> _exportAll(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(resonanceRepositoryProvider);
    final exportService = ExportService(repo);

    final progressNotifier = ValueNotifier<(int, int)>((0, 0));
    final cancelToken = ExportCancelToken();
    var dialogPopped = false;

    void popDialog() {
      if (dialogPopped || !context.mounted) return;
      dialogPopped = true;
      Navigator.of(context).pop();
    }

    const exportTitle = '正在打包导出...';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(exportTitle, TextDirection.ltr);
    });

    showDialog(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => OmaoDialogFrame(
            maxWidth: 360,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              child: ValueListenableBuilder<(int, int)>(
                valueListenable: progressNotifier,
                builder: (_, progress, __) {
                  final current = progress.$1;
                  final total = progress.$2;
                  final ratio = total > 0 ? current / total : 0.0;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        header: true,
                        label: exportTitle,
                        child: const ExcludeSemantics(
                          child: Text(
                            exportTitle,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF262333),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: total > 0 ? ratio : null,
                          minHeight: 4,
                          backgroundColor: const Color(0xFFE7E0F1),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFF6A53A7),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        total > 0 ? '$current / $total' : '准备中...',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF797979),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Semantics(
                        button: true,
                        label: '取消导出',
                        identifier: 'profile.export.cancel',
                        child: ExcludeSemantics(
                          child: GestureDetector(
                            onTap: () {
                              cancelToken.cancel();
                              popDialog();
                            },
                            child: const Text(
                              '取消导出',
                              style: TextStyle(
                                fontSize: 15,
                                color: Color(0xFF6A53A7),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
    );

    try {
      final path = await exportService.exportAll(
        onProgress: (current, total) {
          progressNotifier.value = (current, total);
        },
        cancelToken: cancelToken,
      );
      popDialog();
      // 用户取消后，即使后台 ZIP 编码刚好完成，也不能再弹成功提示。
      if (!context.mounted || cancelToken.isCancelled) return;
      if (path != null) {
        AudioEntryActionSheet.showExportSuccessDialog(context, path);
      }
    } catch (e) {
      popDialog();
      if (!context.mounted || cancelToken.isCancelled) return;
      final message = e.errorDisplayMessage;
      OmaoToast.show(context, message, isSuccess: false);
    } finally {
      // Delay dispose to the next frame so the dialog's
      // ValueListenableBuilder has time to detach its listener.
      Future.microtask(progressNotifier.dispose);
    }
  }
}

class _ProfileAssets {
  const _ProfileAssets._();

  static const background = 'assets/figma/home/home_bg.png';
}

class _ProfileBackdrop extends StatelessWidget {
  const _ProfileBackdrop();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final screenWidth = constraints.maxWidth;
        final scale = screenWidth / 393.0;
        final backgroundHeight = math.max(
          874 * scale,
          constraints.maxHeight + 24 * scale,
        );
        final overlayHeight = math.max(
          857 * scale,
          constraints.maxHeight + 2 * scale,
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: AppColors.background),
            Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -48 * scale,
                  top: -10 * scale,
                  width: 490 * scale,
                  height: backgroundHeight,
                  child: Image.asset(
                    _ProfileAssets.background,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    filterQuality: FilterQuality.high,
                  ),
                ),
                Positioned(
                  left: 0,
                  top: -1 * scale,
                  width: screenWidth,
                  height: overlayHeight,
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(
                        sigmaX: 0.5 * scale,
                        sigmaY: 0.5 * scale,
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              const Color(0xFFE7EAFF).withValues(alpha: 0.36),
                              const Color(0xFF28307C).withValues(alpha: 0.36),
                            ],
                            stops: const [0.10659, 0.69387],
                          ),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.white.withValues(alpha: 0.18),
                          Colors.white.withValues(alpha: 0.08),
                          Colors.transparent,
                        ],
                        stops: const [0.0, 0.32, 1.0],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
