/// 搜索输入框：圆角纸深色底、极简无框。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_form.dart';

class InkSearchField extends StatelessWidget {
  const InkSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    this.hintText = '搜索诗题 / 作者 / 诗句',
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String hintText;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: InkColors.deepPaper,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          const Icon(Icons.search, size: 18, color: InkColors.inkFaint),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              contextMenuBuilder: inkEditContextMenu,
              style: const TextStyle(fontSize: 14, color: InkColors.ink),
              cursorColor: InkColors.vermilion,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: hintText,
                hintStyle:
                    const TextStyle(fontSize: 13.5, color: InkColors.inkFaint),
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (bctx, v, _) => v.text.isEmpty
                ? const SizedBox.shrink()
                : InkWell(
                    onTap: () {
                      controller.clear();
                      onChanged('');
                    },
                    child: const Icon(Icons.close,
                        size: 16, color: InkColors.inkFaint),
                  ),
          ),
        ],
      ),
    );
  }
}
