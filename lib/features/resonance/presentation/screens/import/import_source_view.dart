import 'package:flutter/material.dart';

import '../../../../../core/theme/app_colors.dart';
import '../../../../../core/theme/app_icons.dart';
import 'import_shared_widgets.dart';

/// 选择导入来源页面：文件导入、压缩包导入、ZIP 密码。
class ImportSourceView extends StatelessWidget {
  const ImportSourceView({
    super.key,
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
  final ValueChanged<String?> onPickZip;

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
          Semantics(
            header: true,
            child: const Text(
              '选择导入来源',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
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
          ImportSourceCard(
            iconWidget: AppIcons.icon(
              AppIcons.archiveFile,
              size: 24,
              color: AppColors.primary,
            ),
            title: '文件导入',
            subtitle: '从同一级目录选择音频、视频和关联资源',
            semanticsIdentifier: 'resonance.import.source.files',
            onTap: busy ? null : onPickFiles,
          ),
          const SizedBox(height: 14),
          ImportSourceCard(
            iconWidget: AppIcons.icon(
              AppIcons.archive,
              size: 24,
              color: AppColors.primary,
            ),
            title: '压缩包导入',
            subtitle: '先预览 ZIP 内容，再选择要导入的文件',
            semanticsIdentifier: 'resonance.import.source.zip',
            onTap:
                busy
                    ? null
                    : () => onPickZip(
                      useZipPassword ? passwordController.text.trim() : null,
                    ),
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
                    child: Semantics(
                      textField: true,
                      label: '压缩包密码',
                      identifier: 'resonance.import.zip-password',
                      obscured: true,
                      excludeSemantics: true,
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
