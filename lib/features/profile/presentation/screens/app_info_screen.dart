import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../application/providers/profile_providers.dart';

class AppInfoScreen extends ConsumerWidget {
  const AppInfoScreen({super.key});

  static const _fallbackIcp = '沪ICP备2025135544号-4A';
  static const _fallbackCopyright = 'Copyright 2025-2026\n上海爱洛拓奇科技有限公司 版权所有';
  static const _fallbackAppinfo =
      // 'OMAO 是一款蓝牙硬件配套应用，提供 Live2D 角色交互、'
      // '沉浸式音频播放与蓝牙设备控制功能，为用户带来全新的智能陪伴体验。';
      '';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resourceAsync = ref.watch(appResourceInfoProvider);
    final installedVersionAsync = ref.watch(installedAppVersionProvider);

    // final appinfo = resourceAsync.valueOrNull?.appinfo ?? _fallbackAppinfo;
    const appinfo = _fallbackAppinfo;
    final copyright = _resolveCopyright(resourceAsync.valueOrNull?.copyright);
    final icp = resourceAsync.valueOrNull?.icp ?? _fallbackIcp;

    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          centerTitle: true,
          automaticallyImplyLeading: false,
          title: const Text('App信息和备案信息'),
          leading: const Padding(
            padding: EdgeInsets.only(left: 16),
            child: Center(child: OmaoBackButton(showBackground: false)),
          ),
          leadingWidth: 56,
        ),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                appinfo,
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.6,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              Center(
                child: Column(
                  children: [
                    Text(
                      copyright,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: AppColors.textHint,
                      ),
                    ),
                    const SizedBox(height: 4),
                    installedVersionAsync.when(
                      data:
                          (version) => Text(
                            // '版本 ${version.version} · Build ID ${version.buildNumber ?? '-'}',
                            '版本 ${version.version}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textHint,
                            ),
                          ),
                      loading: () => const SizedBox(height: 18),
                      error: (_, __) => const SizedBox.shrink(),
                    ),
                    const SizedBox(height: 4),
                    Semantics(
                      button: true,
                      label: 'ICP 备案号: $icp',
                      identifier: 'profile.app-info.icp',
                      onTap: () {
                        launchUrl(
                          Uri.parse('https://beian.miit.gov.cn/'),
                          mode: LaunchMode.externalApplication,
                        );
                      },
                      child: ExcludeSemantics(
                        child: RichText(
                          text: TextSpan(
                            text: 'ICP 备案号: ',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textHint,
                            ),
                            children: [
                              TextSpan(
                                text: icp,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppColors.primary,
                                ),
                                recognizer:
                                    TapGestureRecognizer()
                                      ..onTap = () {
                                        launchUrl(
                                          Uri.parse(
                                            'https://beian.miit.gov.cn/',
                                          ),
                                          mode: LaunchMode.externalApplication,
                                        );
                                      },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }

  static String _resolveCopyright(String? remote) {
    final trimmed = remote?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      return trimmed;
    }
    return _fallbackCopyright;
  }
}
