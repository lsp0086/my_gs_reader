/// 表单基础组件：输入框 / 主按钮 / 幽灵按钮（水墨风）。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/theme/ink_theme.dart';

/// 输入框右键（桌面）/长按（移动端）编辑菜单：剪切、拷贝、粘贴、全选。
///
/// 作为键盘快捷键之外的保底通路——纯鼠标操作，不经过系统快捷键与输入法，
/// 规避 macOS 上 Cmd 组合键被菜单栏/IME 拦截导致的复制粘贴失效。
Widget inkEditContextMenu(BuildContext context, EditableTextState state) {
  ContextMenuButtonItem item(String label, VoidCallback onTap) =>
      ContextMenuButtonItem(label: label, onPressed: () {
        onTap();
        state.hideToolbar();
      });
  return AdaptiveTextSelectionToolbar.buttonItems(
    anchors: state.contextMenuAnchors,
    buttonItems: [
      if (state.cutEnabled)
        item('剪切', () => state.cutSelection(SelectionChangedCause.toolbar)),
      if (state.copyEnabled)
        item('拷贝', () => state.copySelection(SelectionChangedCause.toolbar)),
      if (state.pasteEnabled)
        item('粘贴', () => state.pasteText(SelectionChangedCause.toolbar)),
      if (state.selectAllEnabled)
        item('全选', () => state.selectAll(SelectionChangedCause.toolbar)),
    ],
  );
}

class InkField extends StatelessWidget {
  const InkField({
    super.key,
    required this.label,
    required this.controller,
    required this.hint,
    this.obscure = false,
    this.keyboardType,
    this.maxLength,
  });

  final String label;
  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final TextInputType? keyboardType;
  final int? maxLength;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 12.5,
                letterSpacing: 2,
                color: InkColors.inkSoft,
                fontWeight: FontWeight.w500)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscure,
          keyboardType: keyboardType,
          maxLength: maxLength,
          contextMenuBuilder: inkEditContextMenu,
          style: const TextStyle(fontSize: 14, color: InkColors.ink),
          cursorColor: InkColors.vermilion,
          decoration: InputDecoration(
            isCollapsed: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: InkColors.hairline, width: 1),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide:
                  const BorderSide(color: InkColors.vermilion, width: 1.1),
            ),
            counterText: '',
            hintText: hint,
            hintStyle: const TextStyle(fontSize: 13, color: InkColors.inkFaint),
          ),
        ),
      ],
    );
  }
}

class InkPrimaryButton extends StatelessWidget {
  const InkPrimaryButton({super.key, required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: InkColors.vermilion,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          height: 44,
          alignment: Alignment.center,
          child: Text(text,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  letterSpacing: 4,
                  fontWeight: FontWeight.w500)),
        ),
      ),
    );
  }
}

class InkGhostButton extends StatelessWidget {
  const InkGhostButton({super.key, required this.text, required this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: InkColors.hairline, width: 1),
          color: InkColors.card,
        ),
        child: Text(text,
            style: const TextStyle(color: InkColors.ink, fontSize: 14, letterSpacing: 2)),
      ),
    );
  }
}
