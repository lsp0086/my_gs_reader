/// 应用外壳：9:16 letterbox + 底栏双 tab + 加载/错误态。
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:gs_reader/data/poetry_repository.dart';
import 'package:gs_reader/pages/poetry/poetry_tab.dart';
import 'package:gs_reader/pages/settings/settings_tab.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_bottom_bar.dart';
import 'package:provider/provider.dart';

/// 是否桌面平台（需要 letterbox）。
final bool kIsDesktop = !Platform.isAndroid && !Platform.isIOS;

/// 固定 9:16 竖屏壳：桌面端黑底居中，全屏时两侧留黑；移动端满屏。
class LetterboxShell extends StatelessWidget {
  const LetterboxShell({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!kIsDesktop) return child;
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: AspectRatio(
          aspectRatio: 9 / 16,
          child: ClipRect(child: child),
        ),
      ),
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<PoetryRepository>();
    final inner = switch (repo.status) {
      RepoStatus.loading => const _LoadingPane(),
      RepoStatus.error => _ErrorPane(message: repo.errorMessage ?? '未知错误'),
      RepoStatus.ready => _HomeShell(
          tab: _tab,
          onTab: (i) => setState(() => _tab = i),
        ),
    };
    return LetterboxShell(child: Material(color: InkColors.paper, child: inner));
  }
}

class _HomeShell extends StatelessWidget {
  const _HomeShell({required this.tab, required this.onTab});
  final int tab;
  final ValueChanged<int> onTab;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: IndexedStack(index: tab, children: const [
            PoetryTab(),
            SettingsTab(),
          ]),
        ),
        InkBottomBar(currentIndex: tab, onTap: onTab),
      ],
    );
  }
}

class _LoadingPane extends StatelessWidget {
  const _LoadingPane();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('詩',
              style: TextStyle(
                  fontSize: 44,
                  color: InkColors.ink.withValues(alpha: 0.85),
                  fontFamilyFallback: kSerifFallback)),
          const SizedBox(height: 18),
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
                strokeWidth: 1.4, color: InkColors.vermilion),
          ),
          const SizedBox(height: 14),
          const Text('开卷 …',
              style: TextStyle(fontSize: 12.5, color: InkColors.inkFaint)),
        ],
      ),
    );
  }
}

class _ErrorPane extends StatelessWidget {
  const _ErrorPane({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.menu_book_outlined, size: 40, color: InkColors.inkFaint),
            const SizedBox(height: 16),
            const Text('诗卷打不开',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 11.5, color: InkColors.inkFaint, height: 1.8),
            ),
            const SizedBox(height: 12),
            const Text(
              '请先运行打包命令：\ndart run tool/poetry_pack/pack.dart',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: InkColors.inkFaint, height: 1.9),
            ),
          ],
        ),
      ),
    );
  }
}
