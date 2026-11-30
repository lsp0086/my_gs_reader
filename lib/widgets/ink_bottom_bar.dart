/// 自绘底栏：2 个 tab（诗文 / 设置），细墨线 + 朱砂点指示。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/theme/ink_theme.dart';

class InkBottomBar extends StatelessWidget {
  const InkBottomBar({super.key, required this.currentIndex, required this.onTap});

  final int currentIndex;
  final ValueChanged<int> onTap;

  static const _tabs = [
    (Icons.auto_stories_outlined, Icons.auto_stories, '诗文'),
    (Icons.settings_outlined, Icons.settings, '设置'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: InkColors.card,
        border: Border(top: BorderSide(color: InkColors.hairline, width: 0.8)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 54,
          child: Row(
            children: [
              for (var i = 0; i < _tabs.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onTap(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          currentIndex == i ? _tabs[i].$2 : _tabs[i].$1,
                          size: 22,
                          color: currentIndex == i
                              ? InkColors.ink
                              : InkColors.inkFaint,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _tabs[i].$3,
                          style: TextStyle(
                            fontSize: 11,
                            letterSpacing: 2,
                            color: currentIndex == i
                                ? InkColors.ink
                                : InkColors.inkFaint,
                          ),
                        ),
                        const SizedBox(height: 2),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: currentIndex == i
                                ? InkColors.vermilion
                                : Colors.transparent,
                          ),
                        ),
                      ],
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
