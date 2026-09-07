import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../shared/widgets/omao_dialog.dart';

class CreateCollectionDialog extends StatefulWidget {
  const CreateCollectionDialog({
    super.key,
    this.initialValue = '',
    this.title = '新建合集',
    this.hintText = '请输入合集名称',
  });

  final String initialValue;
  final String title;
  final String hintText;

  static Future<String?> show(
    BuildContext context, {
    String initialValue = '',
    String title = '新建合集',
    String hintText = '请输入合集名称',
  }) {
    return showDialog<String>(
      context: context,
      builder:
          (_) => CreateCollectionDialog(
            initialValue: initialValue,
            title: title,
            hintText: hintText,
          ),
    );
  }

  @override
  State<CreateCollectionDialog> createState() => _CreateCollectionDialogState();
}

class _CreateCollectionDialogState extends State<CreateCollectionDialog> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  bool get _canConfirm => _controller.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue)
      ..addListener(_onTextChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTextChanged)
      ..dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return OmaoDialogFrame(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(38, 38, 38, 38),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: Color(0xFF020202),
              ),
            ),
            const SizedBox(height: 18),
            _buildTextField(),
            const SizedBox(height: 28),
            Row(
              children: [
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '取消',
                    semanticsIdentifier: 'resonance.collection.name-cancel',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '确定',
                    semanticsIdentifier: 'resonance.collection.name-confirm',
                    enabled: _canConfirm,
                    filled: true,
                    onTap:
                        _canConfirm
                            ? () => Navigator.of(
                              context,
                            ).pop(_controller.text.trim())
                            : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField() {
    const inputTextStyle = TextStyle(
      color: Color(0xFF2F2F33),
      fontSize: 16,
      fontWeight: FontWeight.w400,
      height: 1.2,
    );

    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x2A6F6F76), width: 1),
      ),
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            // 输入框自身没有可播报的文本，不给 label 读屏只能念出一个空编辑框；
            // 新建与重命名共用本对话框，label 取标题以区分当前语境。
            child: Semantics(
              textField: true,
              label: widget.title,
              identifier: 'resonance.collection.name-field',
              excludeSemantics: true,
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                autofocus: true,
                maxLines: 1,
                cursorColor: AppColors.primary,
                cursorHeight: 18,
                style: inputTextStyle,
                textAlignVertical: TextAlignVertical.center,
                textInputAction: TextInputAction.done,
                onSubmitted:
                    (_) =>
                        _canConfirm
                            ? Navigator.of(context).pop(_controller.text.trim())
                            : null,
                decoration: InputDecoration(
                  hintText: widget.hintText,
                  hintStyle: inputTextStyle.copyWith(
                    color: const Color(0xFF8D8D92),
                  ),
                  border: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 34,
            height: 34,
            child: Opacity(
              opacity: _controller.text.isNotEmpty ? 1 : 0,
              child: IgnorePointer(
                ignoring: _controller.text.isEmpty,
                child: IconButton(
                  onPressed: _controller.clear,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  splashRadius: 17,
                  icon: AppIcons.asset(AppIcons.close2, width: 18, height: 18),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
