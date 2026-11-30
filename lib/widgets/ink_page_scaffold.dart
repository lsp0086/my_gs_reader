/// 推入页通用骨架：返回键 + serif 标题 + 细分割线。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/theme/ink_theme.dart';

class InkPageScaffold extends StatelessWidget {
  const InkPageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.trailing,
    this.onBack,
  });

  final String title;
  final Widget body;
  final Widget? trailing;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    // 推入页路由不自带 Material，为页内 InkWell 提供祖先。
    return Material(
        color: InkColors.paper,
        child: SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 52,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Center(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 3,
                      fontFamilyFallback: kSerifFallback,
                    ),
                  ),
                ),
                Positioned(
                  left: 4,
                  child: InkWell(
                    onTap: onBack ?? () => Navigator.of(context).maybePop(),
                    borderRadius: BorderRadius.circular(20),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(Icons.arrow_back_ios_new,
                          size: 18, color: InkColors.inkSoft),
                    ),
                  ),
                ),
                if (trailing != null)
                  Positioned(right: 8, child: Center(child: trailing!)),
              ],
            ),
          ),
          const Divider(height: 0.8, thickness: 0.8),
          Expanded(child: body),
        ],
      ),
        ));
  }
}
