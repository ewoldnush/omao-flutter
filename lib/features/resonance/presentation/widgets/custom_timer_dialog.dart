import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../../../shared/widgets/omao_toast.dart';

/// 自定义定时关闭时长选择器。
/// 由下向上弹出;返回所选秒数,用户取消时返回 null。
class CustomTimerDialog extends ConsumerStatefulWidget {
  const CustomTimerDialog({
    super.key,
    this.initialHour = 0,
    this.initialMinute = 1,
  });

  /// 初始小时(0-23)。
  final int initialHour;

  /// 初始分钟(0-59)。
  final int initialMinute;

  /// 弹出弹框,返回选择的总秒数;取消返回 null。
  static Future<int?> show(
    BuildContext context, {
    int initialHour = 0,
    int initialMinute = 1,
  }) {
    return showModalBottomSheet<int?>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black26, // 与 _showAnalysisDialog 一致的遮罩
      isScrollControlled: true,
      builder:
          (_) => CustomTimerDialog(
            initialHour: initialHour,
            initialMinute: initialMinute,
          ),
    );
  }

  @override
  ConsumerState<CustomTimerDialog> createState() => _CustomTimerDialogState();
}

class _CustomTimerDialogState extends ConsumerState<CustomTimerDialog> {
  /// 滚轮每行高度。
  static const _itemExtent = 40.0;

  late int _hour;
  late int _minute;
  late final FixedExtentScrollController _hourController;
  late final FixedExtentScrollController _minuteController;

  @override
  void initState() {
    super.initState();
    _hour = widget.initialHour.clamp(0, 23);
    _minute = widget.initialMinute.clamp(0, 59);
    _hourController = FixedExtentScrollController(initialItem: _hour);
    _minuteController = FixedExtentScrollController(initialItem: _minute);
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final tokens = AppearanceTokenCatalog.player(
      ref.watch(appAppearanceProvider),
    );

    // 弹框根节点:透明 Material + 内层有色圆角容器
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          // 弹框背景容器(顶部圆角 24)
          decoration: BoxDecoration(
            color: tokens.secondarySheetBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // —— 顶部横条(drag handle) ——
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFDBD4EE),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // —— 弹框标题:自定义关闭(左对齐) ——
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '自定义关闭',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: tokens.sheetPrimaryText,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // —— 滚轮区:小时 + 分钟 两列(白色圆角卡片) ——
              Container(
                height: 220,
                decoration: BoxDecoration(
                  color: tokens.sheetOptionCardBackground,
                  borderRadius: BorderRadius.circular(18),
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  children: [
                    // 小时滚轮(0-23)
                    Expanded(
                      child: _buildWheel(
                        tokens: tokens,
                        controller: _hourController,
                        max: 24,
                        selected: _hour,
                        unit: '小时',
                        onChanged: (v) => setState(() => _hour = v),
                      ),
                    ),
                    // 分钟滚轮(0-59)
                    Expanded(
                      child: _buildWheel(
                        tokens: tokens,
                        controller: _minuteController,
                        max: 60,
                        selected: _minute,
                        unit: '分钟',
                        onChanged: (v) => setState(() => _minute = v),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              // —— 底部按钮行:取消 / 确定 ——
              Row(
                children: [
                  Expanded(child: _buildCancelButton(tokens)),
                  const SizedBox(width: 12),
                  Expanded(child: _buildConfirmButton()),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建一个滚轮列;上下用 ShaderMask 做透明渐隐,
  /// 仅选中行右侧追加单位文案("小时"/"分钟")。
  ///
  /// 通过"无限 builder 委托 + 模运算归一化"实现双向循环滚动:
  /// 委托不传 childCount,允许任意正负 index;builder/onSelectedItemChanged
  /// 拿到的原始 index 都用 `((raw % max) + max) % max` 归一化到 [0, max)。
  Widget _buildWheel({
    required PlayerAppearanceTokens tokens,
    required FixedExtentScrollController controller,
    required int max,
    required int selected,
    required String unit,
    required ValueChanged<int> onChanged,
  }) {
    // Dart 的 `%` 对负数返回负数,这里包一层得到永远非负的模值。
    int normalize(int rawIndex) => ((rawIndex % max) + max) % max;

    return ShaderMask(
      // 顶部/底部 22% 区域做透明渐隐,模拟 iOS 风格滚轮
      shaderCallback: (rect) {
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
          stops: [0.0, 0.22, 0.78, 1.0],
        ).createShader(rect);
      },
      blendMode: BlendMode.dstIn,
      child: ListWheelScrollView.useDelegate(
        controller: controller,
        itemExtent: _itemExtent,
        diameterRatio: 1.6,
        perspective: 0.003,
        physics: const FixedExtentScrollPhysics(),
        // 滚动停下后把原始 raw 索引归一化再回传给上层
        onSelectedItemChanged: (rawIndex) => onChanged(normalize(rawIndex)),
        childDelegate: ListWheelChildBuilderDelegate(
          // 不传 childCount → builder 可在 (-∞, +∞) 任意 index 上被调用,
          // 实现向上向下都能继续滑动。
          builder: (context, rawIndex) {
            final index = normalize(rawIndex);
            final isSelected = index == selected;
            final numText = index.toString().padLeft(2, '0');
            return Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // 数字:选中态加大加粗变黑,未选中灰色
                  Text(
                    numText,
                    style: TextStyle(
                      fontSize: isSelected ? 22 : 18,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w400,
                      color:
                          isSelected
                              ? tokens.sheetPrimaryText
                              : tokens.timerWheelUnselectedTextColor,
                    ),
                  ),
                  // 仅选中行展示单位文案
                  if (isSelected) ...[
                    const SizedBox(width: 6),
                    Text(
                      unit,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.sheetPrimaryText,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// 底部取消按钮:灰底深灰字,pill 圆角,样式对齐 EditWaveformsMainScreen 取消按钮。
  Widget _buildCancelButton(PlayerAppearanceTokens tokens) {
    return Semantics(
      button: true,
      label: '取消',
      identifier: 'resonance.player.timer.cancel',
      onTap: () => Navigator.of(context).pop(),
      child: ExcludeSemantics(
        child: Material(
          borderRadius: BorderRadius.circular(999),
          color: Colors.transparent,
          child: InkWell(
            onTap: () => Navigator.of(context).pop(),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tokens.sheetCancelButtonBackground,
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text(
                '取消',
                style: TextStyle(fontSize: 15, color: Color(0xFF777777)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 底部确定按钮:紫色渐变 + 白字,样式对齐 EditWaveformsMainScreen 保存按钮。
  Widget _buildConfirmButton() {
    return Semantics(
      button: true,
      label: '确定',
      identifier: 'resonance.player.timer.confirm',
      onTap: _onConfirm,
      child: ExcludeSemantics(
        child: Material(
          borderRadius: BorderRadius.circular(999),
          color: Colors.transparent,
          child: InkWell(
            onTap: _onConfirm,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: const LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Color(0xFFA89AE9), Color(0xFF543A99)],
                  stops: [0.0608, 0.8518],
                  transform: GradientRotation(4.314),
                ),
              ),
              child: const Text(
                '确定',
                style: TextStyle(fontSize: 15, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 校验并提交所选时长:00:00 视为非法,toast 提示后不关闭弹框。
  void _onConfirm() {
    final totalSeconds = _hour * 3600 + _minute * 60;
    if (totalSeconds <= 0) {
      OmaoToast.show(context, '非法时间', isSuccess: false);
      return;
    }
    Navigator.of(context).pop(totalSeconds);
  }
}
