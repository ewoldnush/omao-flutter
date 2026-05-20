import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../application/providers/profile_providers.dart';

class UserAgreementScreen extends ConsumerWidget {
  const UserAgreementScreen({super.key});

  static const _fallbackContent = '''
欢迎使用 OMAO。

1. 服务说明
OMAO 为用户提供音频播放、字幕查看、设备连接与控制等功能。您在使用前应确认自己具备相应的民事行为能力，并自行承担因设备、网络或第三方服务原因导致的使用影响。

2. 账号与使用
您应妥善保管账号、验证码及登录信息，不得将账号借给他人使用。因您保管不善导致的账号风险、资料泄露或损失，由您自行承担。

3. 用户行为规范
您不得利用本应用从事违法违规、侵害他人权益、干扰系统正常运行或破坏平台秩序的行为，不得上传、传播法律法规禁止的内容。

4. 内容与资源
应用内涉及的音频、字幕、图片、文档及相关素材，仅限于合法、合规范围内使用。您应确保自己导入、上传或使用的内容拥有合法来源及使用权利。

5. 设备与网络
部分功能依赖蓝牙、网络、系统权限或第三方平台能力。若因系统限制、设备兼容性、网络波动或第三方服务异常导致功能受限，OMAO 将在合理范围内持续优化，但不对由此产生的间接损失承担责任。

6. 服务调整
我们有权根据业务需要对产品功能、服务内容、页面展示、资源配置或运营策略进行调整、升级、暂停或终止，并将根据实际情况以适当方式告知您。

7. 知识产权
本应用及相关界面、图标、文案、程序、设计与其他内容的知识产权归权利人所有。未经许可，任何人不得擅自复制、修改、传播或用于商业用途。

8. 协议更新
我们可能根据法律法规、监管要求或产品变化对本协议进行更新。更新后内容一经发布即生效；您继续使用本应用，视为您已阅读并同意更新后的协议内容。

9. 联系方式
如您对本协议或产品使用存在疑问，可通过应用内提供的反馈或客服渠道与我们联系。
''';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docAsync = ref.watch(userAgreementDocProvider);
    // 登录/注册场景下无法依赖受鉴权的远端资源，先显示本地保底文案；
    // 登录后若服务端返回了最新协议内容，再用服务端内容覆盖。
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
          title: const Text('用户协议'),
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
