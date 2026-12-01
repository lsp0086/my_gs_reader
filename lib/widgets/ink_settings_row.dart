/// 设置页分组行：图标 + 标题/副标题 + 右箭头，细分割线。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/theme/ink_theme.dart';

class InkSectionLabel extends StatelessWidget {
  const InkSectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          letterSpacing: 3,
          color: InkColors.inkFaint,
        ),
      ),
    );
  }
}

class InkSettingsRow extends StatelessWidget {
  const InkSettingsRow({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.showChevron = true,
    this.trailing,
  })  : assert((icon == null) != (leading == null),
            'icon 与 leading 必须二选一');

  final IconData? icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool showChevron;

  /// 自定义行首组件（如图标 SVG），提供时替代 [icon]。
  final Widget? leading;

  /// 行尾自定义组件（如开关）；提供时替代右箭头。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
        decoration: const BoxDecoration(
          border:
              Border(bottom: BorderSide(color: InkColors.hairline, width: 0.6)),
        ),
        child: Row(
          children: [
            if (leading != null)
              SizedBox.square(
                dimension: 22,
                child: leading,
              )
            else
              Icon(icon!, size: 21, color: InkColors.inkSoft),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      fontFamilyFallback: kSerifFallback,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 12, color: InkColors.inkFaint),
                  ),
                ],
              ),
            ),
            if (trailing != null)
              trailing!
            else if (showChevron)
              const Icon(Icons.chevron_right, size: 18, color: InkColors.inkFaint),
          ],
        ),
      ),
    );
  }
}
