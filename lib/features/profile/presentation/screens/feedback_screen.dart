import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../../../shared/widgets/purple_gradient_button.dart';
import '../../application/providers/profile_providers.dart';

class FeedbackScreen extends ConsumerStatefulWidget {
  const FeedbackScreen({super.key});

  @override
  ConsumerState<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends ConsumerState<FeedbackScreen> {
  final _controller = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          centerTitle: true,
          automaticallyImplyLeading: false,
          title: const Text('建议反馈'),
          leading: const Padding(
            padding: EdgeInsets.only(left: 16),
            child: Center(child: OmaoBackButton(showBackground: false)),
          ),
          leadingWidth: 56,
        ),
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.cardBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Semantics(
                    textField: true,
                    label: '建议反馈',
                    identifier: 'profile.feedback.input',
                    excludeSemantics: true,
                    child: TextField(
                      controller: _controller,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: const InputDecoration(
                        hintText: '请输入您的建议或反馈...',
                        hintStyle: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w300,
                          color: Color(0xFF787878),
                        ),
                        border: InputBorder.none,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Center(
                child: PurpleGradientButton(
                  text: _submitting ? '提交中...' : '提交',
                  enabled: _controller.text.trim().isNotEmpty && !_submitting,
                  semanticsIdentifier: 'profile.feedback.submit',
                  onPressed: () async {
                    setState(() => _submitting = true);
                    try {
                      await ref
                          .read(profileRepositoryProvider)
                          .submitFeedback(_controller.text.trim());
                      if (!mounted) return;
                      OmaoToast.show(context, '感谢您的反馈');
                      if (!mounted) return;
                      Navigator.of(context).pop();
                    } catch (e) {
                      if (!mounted) return;
                      setState(() => _submitting = false);
                      if (!mounted) return;
                      OmaoToast.show(context, '提交失败: $e', isSuccess: false);
                    }
                  },
                ),
              ),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }
}
