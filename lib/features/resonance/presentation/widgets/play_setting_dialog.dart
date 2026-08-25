import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_mode.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../application/providers/play_settings_providers.dart';
import '../../application/providers/player_providers.dart';
import '../../application/services/play_settings_storage.dart';
import '../../domain/models/playlist.dart';
import 'custom_timer_dialog.dart';

/// 播放设置弹框:播放模式选择 + 定时关闭。
/// 由下向上弹出,展示方式与 [ImportInstructionSheet] 一致。
class PlaySettingDialog extends ConsumerStatefulWidget {
  const PlaySettingDialog({super.key});

  /// 弹出入口:在 PlayerScreen 的播放模式按钮点击时调用。
  static Future<void> show(BuildContext context) {
    final tokens = AppearanceTokenCatalog.player(
      ProviderScope.containerOf(context).read(appAppearanceProvider),
    );
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: tokens.secondarySheetBackground,
      builder: (_) => const PlaySettingDialog(),
    );
  }

  @override
  ConsumerState<PlaySettingDialog> createState() => _PlaySettingDialogState();
}

class _PlaySettingDialogState extends ConsumerState<PlaySettingDialog> {
  // 选中色 / 边框灰
  static const _purple = Color(0xFF6A53A7);
  static const _borderGrey = Color(0xFFE5E0EC);

  /// 定时关闭 6 个固定 chip(分钟)。
  static const List<int> _chipMinutes = [15, 30, 45, 60, 90, 120];

  /// 当前弹框选中的播放模式(从 prefs 异步加载后赋值)。
  RepeatMode? _repeatMode;

  /// 上次保存的定时秒数,弹框头部"上次定时"显示用。
  int _lastSleepSeconds = PlaySettingsStorage.defaultSleepDurationSeconds;

  /// 异步加载完成标记;未完成前禁用模式点击,避免空态点击。
  bool _bootstrapped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce('播放设置', TextDirection.ltr);
    });
    unawaited(_bootstrap());
  }

  /// 弹框打开后异步读取 prefs:
  ///   1. 把缓存的播放模式同步到 playlist 服务(保证实际播放行为与持久化一致);
  ///   2. 缓存的上次定时秒数用于头部"上次定时"文案。
  Future<void> _bootstrap() async {
    final storage = ref.read(playSettingsStorageProvider);
    final mode = await storage.getRepeatMode();
    final lastDuration = await storage.getLastSleepDurationSeconds();
    if (!mounted) return;

    final currentPlaylistMode = ref
        .read(playlistServiceProvider)
        .currentPlaylist
        .repeatMode;
    if (currentPlaylistMode != mode) {
      ref.read(playlistServiceProvider).setRepeatMode(mode);
      // 单曲循环与底层 just_audio loop flag 联动
      await ref
          .read(audioPlayerServiceProvider)
          .setSingleTrackLooping(mode == RepeatMode.single);
    }
    setState(() {
      _repeatMode = mode;
      _lastSleepSeconds = lastDuration;
      _bootstrapped = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    // 监听定时器状态,倒计时每秒触发头部 + chip 重绘
    final timer = ref.watch(sleepTimerNotifierProvider);
    final tokens = AppearanceTokenCatalog.player(
      ref.watch(appAppearanceProvider),
    );
    final appearanceMode = ref.watch(appAppearanceProvider);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // —— 顶部横条(drag handle) ——
            ExcludeSemantics(
              child: Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFDBD4EE),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            // —— 区块标题:播放模式 ——
            _sectionLabel('播放模式', tokens),
            const SizedBox(height: 10),
            // —— 播放模式卡片(4 个 item 一排) ——
            _buildRepeatCard(tokens, appearanceMode),
            const SizedBox(height: 18),
            // —— 区块标题:定时关闭 ——
            _sectionLabel('定时关闭', tokens),
            const SizedBox(height: 10),
            // —— 定时关闭卡片(头部行 + 6 chip + 自定义) ——
            _buildTimerCard(timer, tokens, appearanceMode),
          ],
        ),
      ),
    );
  }

  /// 区块小标题,左对齐。
  Widget _sectionLabel(String text, PlayerAppearanceTokens tokens) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Semantics(
          header: true,
          label: text,
          child: ExcludeSemantics(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: tokens.sheetPrimaryText,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── 播放模式卡片 ────────────────────────────────────────────────────────

  /// 4 个 item 等宽并排,各自负责图标 + 文案 + 选中样式。
  Widget _buildRepeatCard(
    PlayerAppearanceTokens tokens,
    AppAppearanceMode appearanceMode,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: tokens.sheetOptionCardBackground,
        borderRadius: BorderRadius.circular(18),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: _buildRepeatItem(
              RepeatMode.listOne,
              '列表一次',
              tokens,
              appearanceMode,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildRepeatItem(
              RepeatMode.sequential,
              '列表循环',
              tokens,
              appearanceMode,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildRepeatItem(
              RepeatMode.single,
              '单曲循环',
              tokens,
              appearanceMode,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildRepeatItem(
              RepeatMode.shuffle,
              '随机播放',
              tokens,
              appearanceMode,
            ),
          ),
        ],
      ),
    );
  }

  /// 单个播放模式 item:
  ///   - 选中:图标外层为紫色小圆角背景(仅包裹图标,不含文案);文案 #49454F
  ///   - 未选中:图标外层为白底 + 灰边小圆角背景;文案 #797979
  /// 文案始终独立位于图标下方,没有背景。
  Widget _buildRepeatItem(
    RepeatMode mode,
    String label,
    PlayerAppearanceTokens tokens,
    AppAppearanceMode appearanceMode,
  ) {
    final isSelected = _bootstrapped && _repeatMode == mode;
    final unselectedBackground =
        appearanceMode.isDark ? Colors.transparent : Colors.white;
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      enabled: _bootstrapped,
      onTap: _bootstrapped ? () => _selectRepeatMode(mode, label) : null,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _bootstrapped ? () => _selectRepeatMode(mode, label) : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // —— 图标容器(选中紫底 / 未选中白底+灰边),仅包裹图标 ——
              Container(
                width: 44,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isSelected ? _purple : unselectedBackground,// 选中时背景色值不变，未选中时Colors.transparent透明色
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected ? _purple : _borderGrey,
                    width: 1,
                  ),
                ),
                child: AppIcons.icon(
                  _repeatItemIconPath(mode),
                  size: 22,
                  color:
                      isSelected
                          ? tokens.repeatModeSelectedIconColor
                          : tokens.repeatModeUnselectedIconColor,
                ),
              ),
              const SizedBox(height: 6),
              // —— item 文案(无背景,跟随选中态切色) ——
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color:
                      isSelected
                          ? tokens.sheetPrimaryText
                          : tokens.secondaryTextColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 播放模式 item 图标：未选中 SVG 原色；选中紫底时统一染白。
  Widget _repeatItemIcon(RepeatMode mode, {required bool isSelected}) {
    final path = _repeatItemIconPath(mode);
    if (!isSelected) {
      return AppIcons.asset(path, width: 22, height: 22);
    }
    return AppIcons.icon(path, size: 22, color: Colors.white);
  }

  /// 播放模式 item 图标路径。
  String _repeatItemIconPath(RepeatMode mode) {
    return switch (mode) {
      RepeatMode.listOne => AppIcons.listOne,
      RepeatMode.sequential => AppIcons.sequential,
      RepeatMode.single => AppIcons.single,
      RepeatMode.shuffle => AppIcons.shuffle,
    };
  }

  /// 选中某播放模式:本地写 prefs + 同步到 playlist 服务 + toast 反馈。
  Future<void> _selectRepeatMode(RepeatMode mode, String label) async {
    if (_repeatMode == mode) return;
    setState(() => _repeatMode = mode);
    final storage = ref.read(playSettingsStorageProvider);
    await storage.setRepeatMode(mode);
    ref.read(playlistServiceProvider).setRepeatMode(mode);
    // 与 just_audio loop 模式联动
    await ref
        .read(audioPlayerServiceProvider)
        .setSingleTrackLooping(mode == RepeatMode.single);
    if (!mounted) return;
    // "随机播放" 文案本身已含"播放",避免出现"随机播放播放"
    final toastText = label.endsWith('播放') ? label : '$label播放';
    OmaoToast.show(context, toastText, isSuccess: true);
  }

  // ── 定时关闭卡片 ────────────────────────────────────────────────────────

  /// 卡片内自上而下:头部行(文案 + 开关) → 6 个 chip → 自定义按钮。
  Widget _buildTimerCard(
    SleepTimerState timer,
    PlayerAppearanceTokens tokens,
    AppAppearanceMode appearanceMode,
  ) {
    final isRunning = timer.enabled;
    final activeDurationMinutes =
        isRunning ? (timer.durationSeconds / 60).round() : null;
    // 自定义判定:倒计时进行中、且时长不在 6 个 chip 之内
    final isCustom =
        isRunning && !_chipMinutes.contains(activeDurationMinutes);

    return Container(
      decoration: BoxDecoration(
        color: tokens.sheetOptionCardBackground,
        borderRadius: BorderRadius.circular(18),
      ),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // —— 头部行:左侧文案 + 右侧开关 ——
          _buildTimerHeaderRow(timer, tokens),
          const SizedBox(height: 14),
          // —— 6 个时长 chip(15/30/45/60/90/120 分钟) ——
          _buildChipRow(timer, tokens, appearanceMode),
          const SizedBox(height: 14),
          // —— 自定义按钮 ——
          _buildCustomButton(
            tokens: tokens,
            isCustom: isCustom,
            customMinutes: activeDurationMinutes,
          ),
        ],
      ),
    );
  }

  /// 头部行:
  ///   - 开关关:显示 "选择时间  上次定时 mm:ss"
  ///     其中 "上次定时 mm:ss" 字号小一号、颜色 #797979,与"选择时间"区分
  ///   - 开关开:显示 "实时倒计时"
  Widget _buildTimerHeaderRow(
    SleepTimerState timer,
    PlayerAppearanceTokens tokens,
  ) {
    final baseStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: tokens.sheetPrimaryText,
    );

    final InlineSpan leftContent;
    if (timer.enabled) {
      leftContent = TextSpan(
        text: _formatDuration(timer.remainingSeconds),
        style: baseStyle,
      );
    } else {
      // 关闭态:前半"选择时间"保持原样,后半"上次定时 mm:ss"小一号 + 灰色
      leftContent = TextSpan(
        style: baseStyle,
        children: [
          TextSpan(text: '选择时间  ',
              style: TextStyle(
                color: tokens.secondaryTextColor,
              )),
          TextSpan(
            text: '上次定时 ${_formatDuration(_lastSleepSeconds)}',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: tokens.secondaryTextColor,
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        // —— 左侧文案(自适应宽度,过长截断;Text.rich 支持双段不同样式) ——
        Expanded(
          child: Text.rich(
            leftContent,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        // —— 右侧开关图标(打开/关闭分别对应一张 PNG) ——
        Semantics(
          button: true,
          checked: timer.enabled,
          label: '定时关闭',
          onTap: () => _toggleSwitch(!timer.enabled),
          child: ExcludeSemantics(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _toggleSwitch(!timer.enabled),
              child: Image.asset(// 定时开关
                timer.enabled ? tokens.switchOpenAsset : tokens.switchCloseAsset,
                width: 42,
                height: 26,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 6 个时长 chip 一行;选中态 = 当前倒计时时长(分钟)与 chip 值相等。
  Widget _buildChipRow(
    SleepTimerState timer,
    PlayerAppearanceTokens tokens,
    AppAppearanceMode appearanceMode,
  ) {
    final activeMinutes =
        timer.enabled ? (timer.durationSeconds / 60).round() : null;

    return Row(
      children: [
        for (var i = 0; i < _chipMinutes.length; i++) ...[
          // chip 间 8px 间距(首个 chip 不加)
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: _buildChip(
              minutes: _chipMinutes[i],
              isSelected: activeMinutes == _chipMinutes[i],
              tokens: tokens,
              appearanceMode: appearanceMode,
            ),
          ),
        ],
      ],
    );
  }

  /// 单个时长 chip:选中紫底白字,未选中白底灰边。
  Widget _buildChip({
    required int minutes,
    required bool isSelected,
    required PlayerAppearanceTokens tokens,
    required AppAppearanceMode appearanceMode,
  }) {
    final unselectedBackground =
        appearanceMode.isDark ? Colors.transparent : Colors.white;
    return Semantics(
      button: true,
      selected: isSelected,
      label: '$minutes 分钟',
      onTap: () => _selectChip(minutes),
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _selectChip(minutes),
          child: Container(
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected ? _purple : unselectedBackground,// 选中时背景色值不变，未选中时Colors.transparent透明色
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected ? _purple : _borderGrey,
                width: 1,
              ),
            ),
            child: Text(
              '$minutes',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color:
                    isSelected
                        ? Colors.white
                        : tokens.sheetPrimaryText,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 自定义按钮:
  ///   - 未启用自定义:展示"自定义",灰字
  ///   - 已启用自定义(时长不在 6 chip 内):展示"自定义 X 分钟",紫字
  Widget _buildCustomButton({
    required PlayerAppearanceTokens tokens,
    required bool isCustom,
    required int? customMinutes,
  }) {
    final label =
        (isCustom && customMinutes != null)
            ? '自定义 $customMinutes 分钟'
            : '自定义';
    return Semantics(
      button: true,
      selected: isCustom,
      label: label,
      onTap: _onCustomTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onCustomTap,
          child: Container(
            width: double.infinity,
            height: 32,
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color:
                    isCustom
                        ? _purple
                        : tokens.secondaryTextColor,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── 交互处理 ────────────────────────────────────────────────────────────

  /// 开关切换:
  ///   关 → 停止倒计时,Toast 提示"已关闭"
  ///   开 → 用 prefs 中的上次时长重新启动倒计时,Toast 提示"XX 分钟后将暂停"
  Future<void> _toggleSwitch(bool turnOn) async {
    final notifier = ref.read(sleepTimerNotifierProvider.notifier);
    if (!turnOn) {
      notifier.stop();
      if (mounted) {
        OmaoToast.show(context, '已关闭', isSuccess: true);
      }
      return;
    }
    final storage = ref.read(playSettingsStorageProvider);
    final seconds = await storage.getLastSleepDurationSeconds();
    notifier.start(seconds);
    if (!mounted) return;
    setState(() => _lastSleepSeconds = seconds);
    final minutes = (seconds / 60).round();
    OmaoToast.show(context, '$minutes 分钟后将暂停', isSuccess: true);
  }

  /// 点 chip:重启倒计时为该 chip 时长 + 写 prefs。
  /// 开关未打开会因 notifier.start 自动联动为开。
  Future<void> _selectChip(int minutes) async {
    final seconds = minutes * 60;
    final notifier = ref.read(sleepTimerNotifierProvider.notifier);
    notifier.start(seconds);
    await ref
        .read(playSettingsStorageProvider)
        .setLastSleepDurationSeconds(seconds);
    if (!mounted) return;
    setState(() => _lastSleepSeconds = seconds);
  }

  /// 点自定义:弹出 CustomTimerDialog,以当前倒计时(或上次时长)做初值。
  /// 返回非空 → 启动倒计时 + 写 prefs。
  Future<void> _onCustomTap() async {
    final timer = ref.read(sleepTimerNotifierProvider);
    final initSeconds =
        timer.durationSeconds > 0 ? timer.durationSeconds : _lastSleepSeconds;
    final initHour = initSeconds ~/ 3600;
    final initMinute = (initSeconds % 3600) ~/ 60;

    final picked = await CustomTimerDialog.show(
      context,
      initialHour: initHour,
      // 全 0 时把分钟拨到 1,避免一打开就处于非法状态
      initialMinute: initMinute == 0 && initHour == 0 ? 1 : initMinute,
    );
    if (picked == null || !mounted) return;

    final notifier = ref.read(sleepTimerNotifierProvider.notifier);
    notifier.start(picked);
    await ref
        .read(playSettingsStorageProvider)
        .setLastSleepDurationSeconds(picked);
    if (!mounted) return;
    setState(() => _lastSleepSeconds = picked);
  }

  // ── 辅助 ────────────────────────────────────────────────────────────────

  /// 秒数格式化:
  ///   小于 1 小时 → "mm:ss"
  ///   大于等于 1 小时 → "h:mm:ss"
  /// 冒号使用全角":",匹配设计稿。
  static String _formatDuration(int seconds) {
    final s = seconds < 0 ? 0 : seconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = sec.toString().padLeft(2, '0');
    if (h > 0) {
      return '$h:$mm:$ss';
    }
    return '$mm:$ss';
  }
}
