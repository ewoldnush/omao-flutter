import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/error/omao_exception.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../../auth/application/providers/auth_providers.dart';
import '../../../resonance/application/providers/resonance_providers.dart';
import '../../../resonance/application/services/export_service.dart';
import '../../domain/models/cancellation_session.dart';
import '../../application/providers/profile_providers.dart';

class DeactivateAccountScreen extends ConsumerStatefulWidget {
  const DeactivateAccountScreen({super.key});

  @override
  ConsumerState<DeactivateAccountScreen> createState() =>
      _DeactivateAccountScreenState();
}

class _DeactivateAccountScreenState
    extends ConsumerState<DeactivateAccountScreen> {
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  Timer? _countdownTimer;
  int _remainingSeconds = 0;
  bool _isSendingCode = false;
  bool _isSubmitting = false;
  CancellationSession? _cancellationSession;

  bool get _hasPhone => _phoneDigits.length == 11;
  bool get _hasCode => _codeController.text.trim().isNotEmpty;
  bool get _canSendCode =>
      !_isSubmitting && !_isSendingCode && _remainingSeconds == 0 && _hasPhone;
  bool get _canConfirm => !_isSubmitting && _hasPhone && _hasCode;

  String get _phoneDigits =>
      _phoneController.text.replaceAll(RegExp(r'\D'), '');

  void _clearCancellationSession({bool resetCountdown = false}) {
    _cancellationSession = null;
    if (resetCountdown) {
      _countdownTimer?.cancel();
      _remainingSeconds = 0;
    }
  }

  void _handlePhoneChanged(String _) {
    final session = _cancellationSession;
    setState(() {
      if (session != null && session.mobile != _phoneDigits) {
        _clearCancellationSession(resetCountdown: true);
      }
    });
  }

  void _showMessage(String message) {
    OmaoToast.show(context, message, isSuccess: false);
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _phoneController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          automaticallyImplyLeading: false,
          title: const Text(
            '注销账号',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w500,
              color: Color(0xFF262333),
            ),
          ),
          leadingWidth: 68,
          leading: const Padding(
            padding: EdgeInsets.only(left: 18, top: 6, bottom: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OmaoBackButton(size: 36, showBackground: false),
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 36, 28, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _FieldLabel('输入手机号码'),
                const SizedBox(height: 14),
                _buildPhoneField(),
                const SizedBox(height: 24),
                const _FieldLabel('输入验证码'),
                const SizedBox(height: 14),
                _buildCodeField(),
                const SizedBox(height: 28),
                Center(
                  child: SizedBox(
                    width: 228,
                    child: _PrimaryActionButton(
                      text: '取消',
                      semanticsIdentifier: 'profile.deactivate.cancel',
                      onTap:
                          _isSubmitting
                              ? null
                              : () => Navigator.of(context).pop(),
                      gradient: AppColors.purpleButtonGradient,
                      textColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: SizedBox(
                    width: 228,
                    child: _PrimaryActionButton(
                      text: _isSubmitting ? '注销中...' : '确定注销',
                      semanticsIdentifier: 'profile.deactivate.confirm',
                      onTap: _canConfirm ? _handleDeactivatePressed : null,
                      backgroundColor: Colors.white.withValues(
                        alpha: _canConfirm ? 0.96 : 0.86,
                      ),
                      textColor: const Color(0xFFAAA6B6),
                    ),
                  ),
                ),
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPhoneField() {
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Text(
              '+86',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w400,
                color: Color(0xFF575466),
              ),
            ),
            const SizedBox(width: 7),
            Container(width: 1, height: 15, color: const Color(0xFF9F9AAC)),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(11),
                ],
                decoration: const InputDecoration(
                  isCollapsed: true,
                  hintText: '请输入手机号',
                  hintStyle: TextStyle(fontSize: 16, color: Color(0xFFB5B1C1)),
                  border: InputBorder.none,
                ),
                style: const TextStyle(fontSize: 16, color: Color(0xFF575466)),
                onChanged: _handlePhoneChanged,
              ),
            ),
            if (_phoneController.text.isNotEmpty)
              Semantics(
                button: true,
                label: '清除手机号',
                identifier: 'profile.deactivate.clear-phone',
                onTap: () {
                  _phoneController.clear();
                  setState(() {
                    _clearCancellationSession(resetCountdown: true);
                  });
                },
                child: ExcludeSemantics(
                  child: GestureDetector(
                    onTap: () {
                      _phoneController.clear();
                      setState(() {
                        _clearCancellationSession(resetCountdown: true);
                      });
                    },
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: const BoxDecoration(
                        color: Color(0xFF918C9F),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.close,
                        size: 13,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 11),
        Container(height: 1, color: const Color(0xFFC2BDD2)),
      ],
    );
  }

  Widget _buildCodeField() {
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: TextField(
                controller: _codeController,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                decoration: const InputDecoration(
                  isCollapsed: true,
                  hintText: '请输入验证码',
                  hintStyle: TextStyle(fontSize: 16, color: Color(0xFFB5B1C1)),
                  border: InputBorder.none,
                ),
                style: const TextStyle(fontSize: 16, color: Color(0xFF575466)),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            Builder(
              builder: (context) {
                final sendLabel =
                    _isSendingCode
                        ? '发送中'
                        : _remainingSeconds > 0
                        ? '已发送，剩余$_remainingSeconds秒'
                        : '获取验证码';
                return Semantics(
                  button: true,
                  label: sendLabel,
                  identifier: 'profile.deactivate.send-code',
                  enabled: _canSendCode,
                  onTap: _canSendCode ? _sendCode : null,
                  child: ExcludeSemantics(
                    child: GestureDetector(
                      onTap: _canSendCode ? _sendCode : null,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 100,
                        height: 30,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(15),
                          gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors:
                                _canSendCode
                                    ? const [
                                      Color(0xFFC5B2EF),
                                      Color(0xFFAF98E4),
                                    ]
                                    : const [
                                      Color(0xFFD2C6EE),
                                      Color(0xFFC7BADF),
                                    ],
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          _isSendingCode
                              ? '发送中...'
                              : _remainingSeconds > 0
                              ? '已发送(${_remainingSeconds}s)'
                              : '获取验证码',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFFF7F2FF),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 11),
        Container(height: 1, color: const Color(0xFFC2BDD2)),
      ],
    );
  }

  Future<void> _sendCode() async {
    if (!_canSendCode) {
      return;
    }

    setState(() {
      _isSendingCode = true;
    });

    try {
      final session = await ref
          .read(profileRepositoryProvider)
          .sendDeactivateCode(_phoneController.text);
      if (!mounted) return;
      setState(() {
        _cancellationSession = session;
      });
      _startCountdown();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _clearCancellationSession();
      });
      _showMessage(e.errorDisplayMessage);
    } finally {
      if (mounted) {
        setState(() {
          _isSendingCode = false;
        });
      }
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    setState(() {
      _remainingSeconds = 45;
    });
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _remainingSeconds -= 1;
        if (_remainingSeconds <= 0) {
          _remainingSeconds = 0;
          timer.cancel();
        }
      });
    });
  }

  Future<void> _handleDeactivatePressed() async {
    final session = _cancellationSession;
    if (session == null) {
      _showMessage('请先获取验证码');
      return;
    }
    if (session.mobile != _phoneDigits) {
      setState(() {
        _clearCancellationSession(resetCountdown: true);
      });
      _showMessage('手机号已变更，请重新获取验证码');
      return;
    }

    final exportChoice = await _showExportDecisionDialog();
    if (exportChoice == null || !mounted) {
      return;
    }

    if (!exportChoice) {
      final confirmed = await _showWarningDialog();
      if (confirmed != true || !mounted) {
        return;
      }
    }

    await _runDeactivationFlow(exportBeforeDeactivate: exportChoice);
  }

  Future<void> _runDeactivationFlow({
    required bool exportBeforeDeactivate,
  }) async {
    final session = _cancellationSession;
    if (session == null) {
      _showMessage('请先获取验证码');
      return;
    }

    if (_isSubmitting) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      if (exportBeforeDeactivate) {
        final exportPath = await _exportAllResources();
        if (!mounted) return;
        if (exportPath == null) {
          return;
        }

        final confirmed = await _showWarningDialog();
        if (confirmed != true || !mounted) {
          return;
        }
      }

      final auth = ref.read(authNotifierProvider.notifier);
      await auth.beginAccountDeactivation();
      try {
        await ref
            .read(profileRepositoryProvider)
            .deactivateAccount(session: session, code: _codeController.text);
      } finally {
        // A failed cancellation request must not reactivate local output or
        // retain this account's session data.
        await auth.logout(purgeLocalData: true);
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage(e.errorDisplayMessage);
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<bool?> _showExportDecisionDialog() {
    return showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder:
          (ctx) => _PromptDialog(
            title: '提示',
            message: '是否要一键导出目前资源',
            leftLabel: '直接注销',
            rightLabel: '一键导出',
            leftSemanticsIdentifier: 'profile.deactivate.export.skip',
            rightSemanticsIdentifier: 'profile.deactivate.export.confirm',
            onLeft: () => Navigator.of(ctx).pop(false),
            onRight: () => Navigator.of(ctx).pop(true),
          ),
    );
  }

  Future<bool?> _showWarningDialog() {
    return showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder:
          (ctx) => _PromptDialog(
            title: '提示',
            message: '注销之后，账号信息将无法恢复，\n请谨慎操作',
            leftLabel: '确定',
            rightLabel: '取消',
            leftFilled: false,
            rightFilled: true,
            leftSemanticsIdentifier: 'profile.deactivate.warn.confirm',
            rightSemanticsIdentifier: 'profile.deactivate.warn.cancel',
            onLeft: () => Navigator.of(ctx).pop(true),
            onRight: () => Navigator.of(ctx).pop(false),
          ),
    );
  }

  Future<String?> _exportAllResources() async {
    final repo = ref.read(resonanceRepositoryProvider);
    final exportService = ExportService(repo);

    final progressNotifier = ValueNotifier<(int, int)>((0, 0));
    const progressTitle = '正在打包导出...';
    SemanticsService.announce(progressTitle, TextDirection.ltr);

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.3),
      builder:
          (_) => OmaoDialogFrame(
            child: Padding(
              padding: const EdgeInsets.all(24),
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
                        label: progressTitle,
                        child: const ExcludeSemantics(
                          child: Text(
                            progressTitle,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ExcludeSemantics(
                        child: LinearProgressIndicator(
                          value: total > 0 ? ratio : null,
                          backgroundColor: const Color(0xFFE0E0E0),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFF6A53A7),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      ExcludeSemantics(
                        child: Text(
                          total > 0 ? '$current / $total' : '准备中...',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF797979),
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
      return await exportService.exportAll(
        onProgress: (current, total) {
          progressNotifier.value = (current, total);
        },
      );
    } finally {
      progressNotifier.dispose();
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
    }
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: Color(0xFF605C6E),
      ),
    );
  }
}

class _PrimaryActionButton extends StatelessWidget {
  const _PrimaryActionButton({
    required this.text,
    required this.onTap,
    this.gradient,
    this.backgroundColor,
    required this.textColor,
    this.semanticsIdentifier,
  });

  final String text;
  final VoidCallback? onTap;
  final Gradient? gradient;
  final Color? backgroundColor;
  final Color textColor;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: text,
      identifier: semanticsIdentifier,
      enabled: onTap != null,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: onTap == null ? 0.78 : 1,
            child: Container(
              height: 37,
              decoration: BoxDecoration(
                gradient: gradient,
                color: gradient == null ? backgroundColor : null,
                borderRadius: BorderRadius.circular(18.5),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF7D66C9).withValues(alpha: 0.14),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: textColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    required this.message,
    required this.leftLabel,
    required this.rightLabel,
    required this.onLeft,
    required this.onRight,
    this.leftFilled = false,
    this.rightFilled = true,
    this.leftSemanticsIdentifier,
    this.rightSemanticsIdentifier,
  });

  final String title;
  final String message;
  final String leftLabel;
  final String rightLabel;
  final VoidCallback onLeft;
  final VoidCallback onRight;
  final bool leftFilled;
  final bool rightFilled;
  final String? leftSemanticsIdentifier;
  final String? rightSemanticsIdentifier;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SemanticsService.announce(widget.title, TextDirection.ltr);
    });
  }

  @override
  Widget build(BuildContext context) {
    return OmaoDialogFrame(
      maxWidth: 286,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              label: widget.title,
              child: ExcludeSemantics(
                child: Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF9E84E8),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              widget.message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                height: 1.45,
                fontWeight: FontWeight.w600,
                color: Color(0xFF2C2934),
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OmaoDialogActionButton(
                    label: widget.leftLabel,
                    semanticsIdentifier: widget.leftSemanticsIdentifier,
                    onTap: widget.onLeft,
                    filled: widget.leftFilled,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OmaoDialogActionButton(
                    label: widget.rightLabel,
                    semanticsIdentifier: widget.rightSemanticsIdentifier,
                    onTap: widget.onRight,
                    filled: widget.rightFilled,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
