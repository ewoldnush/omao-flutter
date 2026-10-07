import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';

class NotificationPermissionPromptResult {
  const NotificationPermissionPromptResult({
    required this.openSettings,
    required this.dontRemindAgain,
  });

  final bool openSettings;
  final bool dontRemindAgain;
}

/// Android 通知权限引导弹框，视觉结构与控制器悬浮窗权限弹框保持一致。
class AndroidNotificationPermissionSheet extends ConsumerStatefulWidget {
  const AndroidNotificationPermissionSheet({
    super.key,
    this.afterSettings = false,
  });

  static const _title = '开启通知权限';
  static const _confirmationTitle = '确认通知权限';

  final bool afterSettings;

  static Future<NotificationPermissionPromptResult?> show(
    BuildContext context, {
    bool afterSettings = false,
  }) {
    final tokens = AppearanceTokenCatalog.player(
      ProviderScope.containerOf(context).read(appAppearanceProvider),
    );
    return showModalBottomSheet<NotificationPermissionPromptResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: tokens.secondarySheetBackground,
      builder:
          (_) =>
              AndroidNotificationPermissionSheet(afterSettings: afterSettings),
    );
  }

  @override
  ConsumerState<AndroidNotificationPermissionSheet> createState() =>
      _AndroidNotificationPermissionSheetState();
}

class _AndroidNotificationPermissionSheetState
    extends ConsumerState<AndroidNotificationPermissionSheet> {
  bool _dontRemindAgain = false;

  String get _title =>
      widget.afterSettings
          ? AndroidNotificationPermissionSheet._confirmationTitle
          : AndroidNotificationPermissionSheet._title;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        _title,
        TextDirection.ltr,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final playerTokens = AppearanceTokenCatalog.player(appearanceMode);
    final controllerTokens = AppearanceTokenCatalog.controller(appearanceMode);
    final titleColor = playerTokens.sheetPrimaryText;
    final descriptionColor = playerTokens.secondaryTextColor;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              label: _title,
              child: ExcludeSemantics(
                child: Text(
                  _title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Divider(
              height: 1,
              color: controllerTokens.waveformEditDividerColor,
            ),
            const SizedBox(height: 20),
            Text(
              widget.afterSettings
                  ? '请确认你已在系统设置中开启 OMAO 通知权限，确认后将尝试显示当前播放通知。'
                  : '开启后可在通知栏查看和控制当前播放。',
              style: TextStyle(
                fontSize: 14,
                height: 1.6,
                color: descriptionColor,
              ),
            ),
            const SizedBox(height: 20),
            _StepRow(
              index: 1,
              title: widget.afterSettings ? '已返回 OMAO' : '前往系统设置',
              subtitle: widget.afterSettings ? '请确认刚才已开启通知权限' : '点击下方按钮打开通知权限页',
              titleColor: titleColor,
              subtitleColor: descriptionColor,
            ),
            const SizedBox(height: 16),
            _StepRow(
              index: 2,
              title: widget.afterSettings ? '确认通知权限已开启' : '开启 OMAO 通知权限',
              subtitle: widget.afterSettings ? '点击下方按钮继续' : '允许 OMAO 显示通知栏播放通知',
              titleColor: titleColor,
              subtitleColor: descriptionColor,
            ),
            const SizedBox(height: 16),
            _StepRow(
              index: 3,
              title: widget.afterSettings ? '触发播放通知' : '返回 OMAO',
              subtitle: widget.afterSettings ? '重新发布当前播放状态' : '授权后即可查看播放通知',
              titleColor: titleColor,
              subtitleColor: descriptionColor,
            ),
            const SizedBox(height: 32),
            if (!widget.afterSettings) ...[
              Semantics(
                label: '不再提醒',
                checked: _dontRemindAgain,
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _dontRemindAgain,
                  onChanged: (value) {
                    setState(() => _dontRemindAgain = value ?? false);
                  },
                  title: const Text('不再提醒'),
                  controlAffinity: ListTileControlAffinity.leading,
                  horizontalTitleGap: 4,
                  minLeadingWidth: 24,
                  activeColor: titleColor,
                  checkColor: Colors.white,
                  dense: true,
                ),
              ),
              const SizedBox(height: 12),
            ],
            Semantics(
              button: true,
              label: widget.afterSettings ? '已打开通知权限' : '去系统设置',
              identifier:
                  widget.afterSettings
                      ? 'player.notification-permission.confirm-settings'
                      : 'player.notification-permission.open-settings',
              child: ExcludeSemantics(
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [Color(0xFFA89AE9), Color(0xFF543A99)],
                        stops: [0.0608, 0.8518],
                        transform: GradientRotation(4.314),
                      ),
                    ),
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).pop(
                          NotificationPermissionPromptResult(
                            openSettings: !widget.afterSettings,
                            dontRemindAgain: _dontRemindAgain,
                          ),
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: Text(
                        widget.afterSettings ? '已打开通知权限' : '去系统设置',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              button: true,
              label: '暂不开启',
              identifier: 'player.notification-permission.cancel',
              child: ExcludeSemantics(
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).pop(
                        NotificationPermissionPromptResult(
                          openSettings: false,
                          dontRemindAgain: _dontRemindAgain,
                        ),
                      );
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          controllerTokens.waveformEditCancelButtonBackground,
                      foregroundColor: const Color(0xFF777777),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    child: const Text(
                      '暂不开启',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.index,
    required this.title,
    required this.subtitle,
    required this.titleColor,
    required this.subtitleColor,
  });

  final int index;
  final String title;
  final String subtitle;
  final Color titleColor;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: Color(0xFFF2F0FA),
            shape: BoxShape.circle,
          ),
          child: Text(
            '$index',
            style: const TextStyle(
              color: Color(0xFF6A53A7),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: subtitleColor,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
