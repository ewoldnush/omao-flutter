import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../../shared/widgets/omao_dialog.dart';

class VerificationPromptDialog extends StatefulWidget {
  const VerificationPromptDialog({super.key});

  static Future<bool?> show(BuildContext context) {
    return showDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (_) => const VerificationPromptDialog(),
    );
  }

  @override
  State<VerificationPromptDialog> createState() =>
      _VerificationPromptDialogState();
}

class _VerificationPromptDialogState extends State<VerificationPromptDialog> {
  static const _title = '认证提示';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(_title, TextDirection.ltr);
    });
  }

  @override
  Widget build(BuildContext context) {
    return OmaoDialogFrame(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              label: _title,
              child: const ExcludeSemantics(
                child: Text(
                  _title,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF262333),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              '根据相关法律法规要求，此功能仅面对成年用户开放。如您已满18周岁，请完成年龄认证后使用。我们仅进行必要的年龄核验，不会影响您的隐私安全。',
              style: TextStyle(
                fontSize: 14,
                height: 1.6,
                color: Color(0xFF5E5968),
              ),
              textAlign: TextAlign.left,
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '返回',
                    semanticsIdentifier: 'auth.verification.prompt.back',
                    onTap: () => Navigator.of(context).pop(false),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '去认证',
                    filled: true,
                    semanticsIdentifier: 'auth.verification.prompt.confirm',
                    onTap: () => Navigator.of(context).pop(true),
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
