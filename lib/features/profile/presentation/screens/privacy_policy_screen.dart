import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../application/providers/profile_providers.dart';

class PrivacyPolicyScreen extends ConsumerWidget {
  const PrivacyPolicyScreen({super.key});

  static const _fallbackContent = '''
欢迎您使用 OMAO。我们重视您的个人信息与隐私保护，并将按照合法、正当、必要原则处理您的相关信息。

1. 我们可能收集的信息
在您使用注册登录、账号安全、蓝牙连接、音频导入、头像设置、问题反馈等功能时，我们可能收集您主动提供的信息，以及实现功能所必需的设备信息、日志信息、权限授权状态等。

2. 信息使用目的
我们收集和使用相关信息，主要用于提供账号服务、完成身份识别、保存使用设置、支持蓝牙设备连接、实现资源导入导出、优化产品体验、排查故障并保障服务安全。

3. 权限说明
根据您使用的功能不同，应用可能申请网络、蓝牙、存储、相册、相机等系统权限。相关权限仅在对应功能场景下使用；若您拒绝授权，可能导致部分功能无法正常使用。

4. 信息共享与披露
除法律法规另有规定，或为实现您明确要求的服务所必需外，我们不会向无关第三方出售您的个人信息。若确需共享，我们会在合法合规前提下采取必要的安全保护措施。

5. 信息存储与安全
我们会采取合理的技术与管理措施保护您的信息安全，尽量防止信息被未经授权访问、披露、篡改或丢失。但互联网环境并非绝对安全，请您妥善保管账号与设备。

6. 您的权利
您可以通过应用内已有功能或联系我们，对您的个人信息进行查询、更正、删除、注销账号或撤回部分授权。不同操作可能会影响相关功能的继续使用。

7. 未成年人保护
若您为未成年人，应在监护人指导下阅读并使用本应用。若监护人认为未成年人提交了不适当的信息，可联系我们依法处理。

8. 政策更新
我们可能根据产品功能、法律法规或监管要求对本政策进行更新。更新后的内容将通过应用内页面或其他合理方式展示，您继续使用本应用即视为同意更新后的内容。

9. 联系我们
如您对本隐私政策或个人信息保护事项有疑问，可通过应用内反馈或客服渠道与我们联系。
''';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docAsync = ref.watch(privacyPolicyDocProvider);
    // 登录/注册场景下无法依赖受鉴权的远端资源，先显示本地保底文案；
    // 登录后若服务端返回了最新隐私政策，再用服务端内容覆盖。
    final content =
        (docAsync.valueOrNull?.trim().isNotEmpty ?? false)
            ? docAsync.valueOrNull!.trim()
            : _fallbackContent;

    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          centerTitle: true,
          automaticallyImplyLeading: false,
          title: const Text('隐私政策'),
          leading: const Padding(
            padding: EdgeInsets.only(left: 16),
            child: Center(child: OmaoBackButton(showBackground: false)),
          ),
          leadingWidth: 56,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Text(
            content,
            style: const TextStyle(
              fontSize: 15,
              height: 1.8,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
