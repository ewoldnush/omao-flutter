import 'package:flutter/material.dart';

import '../../../../shared/widgets/omao_back_button.dart';

/// 悬浮窗权限帮助页。
class FloatingOverlayHelpScreen extends StatelessWidget {
  const FloatingOverlayHelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: OmaoBackButton(
          onTap: () => Navigator.of(context).maybePop(),
          semanticLabel: '返回',
          semanticsIdentifier: 'controller.overlay-help.back',
        ),
        title: Semantics(
          header: true,
          label: '悬浮窗权限帮助',
          child: ExcludeSemantics(
            child: Text('悬浮窗权限帮助'),
          ),
        ),
      ),
      body: const Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          '在系统设置中找到「显示在其他应用上层」或「悬浮窗」，'
          '为 OMAO 开启权限后，即可在其他 App 上层使用设备控制悬浮框。',
          style: TextStyle(fontSize: 16, height: 1.6),
        ),
      ),
    );
  }
}
