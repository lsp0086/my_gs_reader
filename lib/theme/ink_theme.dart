/// 简约水墨主题：纸色底、墨色字、朱砂点缀。
///
/// 刻意避开 Flutter 默认 Material 视觉：无阴影卡片、细分割线、
/// 大留白、serif 正文。Material 仅作底座，视觉全部由自定义组件承担。
library;

import 'package:flutter/material.dart';

class InkColors {
  static const paper = Color(0xFFF6F2E9);
  static const card = Color(0xFFFCFAF3);
  static const deepPaper = Color(0xFFECE5D4);
  static const ink = Color(0xFF2C2A26);
  static const inkSoft = Color(0xFF6F6A5F);
  static const inkFaint = Color(0xFFA9A294);
  static const hairline = Color(0xFFE2DAC8);
  static const vermilion = Color(0xFFB03A2E);
  static const vermilionFaint = Color(0x14B03A2E);
}

const List<String> kSerifFallback = [
  'Songti SC', // macOS / iOS
  'STSong', // macOS 旧版
  'SimSun', // Windows 宋体
  'Noto Serif SC', // Android / Linux
  'Noto Serif CJK SC', // Linux
  'serif',
];

ThemeData buildInkTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: InkColors.vermilion,
      surface: InkColors.paper,
    ),
    scaffoldBackgroundColor: InkColors.paper,
    splashFactory: InkSparkle.splashFactory,
  );
  return base.copyWith(
    textTheme: base.textTheme
        .apply(bodyColor: InkColors.ink, displayColor: InkColors.ink)
        .apply(fontFamilyFallback: kSerifFallback),
    dividerTheme: const DividerThemeData(
      color: InkColors.hairline,
      thickness: 0.8,
      space: 0.8,
    ),
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
  );
}

/// 正文 serif 样式（诗词展示用）。
TextStyle poemTextStyle(double size, {Color? color, double? height}) =>
    TextStyle(
      fontSize: size,
      color: color ?? InkColors.ink,
      height: height ?? 2.0,
      fontFamilyFallback: kSerifFallback,
    );
