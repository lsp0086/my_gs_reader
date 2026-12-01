/// 繁简显示切换的展示层助手。
///
/// 设置页开启「繁体显示」后，诗文文本（标题/作者/正文/注释）在展示前
/// 经 S2T 单字一对一转为繁体；收藏 key、搜索索引、复制源仍用语料原文
/// （简体），不随显示开关变化。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/data/s2t.dart';
import 'package:gs_reader/services/settings_store.dart';
import 'package:provider/provider.dart';

extension TradDisplay on BuildContext {
  /// 按当前设置把语料文本转为展示文本（未开启繁体显示时原样返回）。
  String trad(String text) {
    if (text.isEmpty || !watch<SettingsStore>().traditional) return text;
    return read<S2T>().toTraditional(text);
  }
}