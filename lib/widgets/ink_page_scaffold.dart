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
                // 标题限宽：给两侧按钮留位，超出省略；点击标题看完整题名。
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width -
                          (trailing != null ? 124 : 76),
                    ),
                    child: InkWell(
                      onTap: () => _showFullTitle(context),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 3,
                            fontFamilyFallback: kSerifFallback,
                          ),
                        ),
                      ),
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

  /// 点击顶栏标题：完整题名弹出（长题名可滚动，不遮挡按钮）。
  void _showFullTitle(BuildContext context) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black38,
      builder: (ctx) => Dialog(
        backgroundColor: InkColors.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: InkColors.hairline, width: 0.8)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(ctx).width - 96,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.5,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 4),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 18, 22, 4),
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      height: 1.6,
                      letterSpacing: 1,
                      color: InkColors.ink,
                      fontFamilyFallback: kSerifFallback,
                    ),
                  ),
                ),
              ),
              const Divider(height: 0.8, thickness: 0.8),
              InkWell(
                onTap: () => Navigator.of(ctx).pop(),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
                child: const SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: Center(
                    child: Text('关闭',
                        style: TextStyle(
                            fontSize: 14,
                            color: InkColors.inkSoft,
                            fontFamilyFallback: kSerifFallback)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
