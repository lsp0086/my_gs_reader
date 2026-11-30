/// 轻量提示浮层（替代 Material SnackBar 的水墨风 toast）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gs_reader/theme/ink_theme.dart';

void showInkToast(BuildContext context, String message) {
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => Positioned(
      bottom: 96,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: _ToastCard(message: message),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  Timer(const Duration(milliseconds: 2200), () {
    if (entry.mounted) entry.remove();
  });
}

class _ToastCard extends StatefulWidget {
  const _ToastCard({required this.message});
  final String message;

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
        ..forward();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: CurvedAnimation(parent: _ctrl, curve: Curves.easeOut),
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.4), end: Offset.zero)
            .animate(_ctrl),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            color: InkColors.ink.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            widget.message,
            style: const TextStyle(color: InkColors.paper, fontSize: 13.5),
          ),
        ),
      ),
    );
  }
}
