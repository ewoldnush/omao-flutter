import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../shared/widgets/omao_dialog.dart';

class IdentityData {
  final String name;
  final String idNumber;

  const IdentityData({required this.name, required this.idNumber});
}

class IdentityInputDialog extends StatefulWidget {
  const IdentityInputDialog({super.key});

  static Future<IdentityData?> show(BuildContext context) {
    return showDialog<IdentityData>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (_) => const IdentityInputDialog(),
    );
  }

  @override
  State<IdentityInputDialog> createState() => _IdentityInputDialogState();
}

class _IdentityInputDialogState extends State<IdentityInputDialog> {
  final _idNumberController = TextEditingController();
  final _nameController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _idNumberController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  bool get _isValid =>
      _idNumberController.text.length == 18 &&
      _nameController.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return OmaoDialogFrame(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '身份认证',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: Color(0xFF262333),
              ),
            ),
            const SizedBox(height: 20),
            _buildInput(
              controller: _idNumberController,
              hint: '请输入身份证号',
              keyboardType: TextInputType.text,
              inputFormatters: [
                LengthLimitingTextInputFormatter(18),
              ],
            ),
            const SizedBox(height: 12),
            _buildInput(
              controller: _nameController,
              hint: '请输入姓名',
            ),
            if (_errorText != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _errorText!,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFFE53935),
                  ),
                ),
              ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '取消',
                    onTap: () => Navigator.of(context).pop(null),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '确定',
                    filled: true,
                    enabled: _isValid,
                    onTap: _isValid ? _submit : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInput({
    required TextEditingController controller,
    required String hint,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD9D9DD)),
      ),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        inputFormatters: inputFormatters,
        style: const TextStyle(
          fontSize: 14,
          color: Color(0xFF262333),
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: Color(0xFFACA5B7)),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          suffixIcon:
              controller.text.isNotEmpty
                  ? IconButton(
                    icon: const Icon(Icons.cancel, size: 18),
                    onPressed: () {
                      controller.clear();
                      setState(() => _errorText = null);
                    },
                  )
                  : null,
        ),
        onChanged: (_) => setState(() => _errorText = null),
      ),
    );
  }

  void _submit() {
    if (!_isValid) {
      setState(() => _errorText = '请检查信息是否正确');
      return;
    }
    Navigator.of(context).pop(
      IdentityData(
        name: _nameController.text.trim(),
        idNumber: _idNumberController.text.trim(),
      ),
    );
  }
}
