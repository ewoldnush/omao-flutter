import 'package:flutter/material.dart';

/// 无障碍权限帮助页。正文待定，先占位。
class AccessibilityHelpScreen extends StatelessWidget {
  const AccessibilityHelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('无障碍权限帮助')),
      body: const Padding(
        padding: EdgeInsets.all(24),
        child: Text('无障碍权限操作说明内容待定。', style: TextStyle(fontSize: 16, height: 1.6)),
      ),
    );
  }
}
