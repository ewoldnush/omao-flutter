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
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: Color(0xFF1C1B1F),
              ),
            ),
            const SizedBox(height: 18),
            _buildTextField(),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '取消',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '确定',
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
      fontSize: 14,
      height: 1.2,
      color: AppColors.textPrimary,
    );

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFD9D9DD)),
        ),
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          autofocus: true,
          maxLines: 1,
          cursorColor: AppColors.primary,
          cursorHeight: 18,
          style: inputTextStyle,
          textAlignVertical: TextAlignVertical.center,
          strutStyle: const StrutStyle(
            fontSize: 14,
            height: 1.2,
            forceStrutHeight: true,
          ),
          textInputAction: TextInputAction.done,
          onSubmitted:
              (_) =>
                  _canConfirm
                      ? Navigator.of(context).pop(_controller.text.trim())
                      : null,
          decoration: InputDecoration(
            hintText: widget.hintText,
            hintStyle: inputTextStyle.copyWith(color: AppColors.textHint),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            suffixIcon:
                _controller.text.isEmpty
                    ? null
                    : IconButton(
                      onPressed: _controller.clear,
                      splashRadius: 18,
                      padding: const EdgeInsets.all(8),
                      icon: AppIcons.asset(
                        AppIcons.close2,
                        width: 18,
                        height: 18,
                      ),
                    ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 40,
              minHeight: 40,
            ),
          ),
        ),
      ),
    );
  }
}
