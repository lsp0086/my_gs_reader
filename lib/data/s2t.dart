/// 繁↔简单字映射（源自 OpenCC TSCharacters 单字一对一子集，~3100 对）。
///
/// 纯 Dart 实现，packer（读文件）与 app（读 asset）共用。
/// 注意：繁简汉字在 UTF-8 下均为 3 字节，因此按字替换是「等长变换」，
/// 归一化标题 blob 与原文 blob 可共用同一套 offset/len。
library;

/// 归一化时的映射表：繁→简。
class S2T {
  final Map<int, int> _t2s;
  final Map<int, int> _s2t;

  S2T._(this._t2s, this._s2t);

  factory S2T.fromMapText(String content) {
    final t2s = <int, int>{};
    final s2t = <int, int>{};
    for (final line in content.split('\n')) {
      final l = line.trim();
      if (l.isEmpty || l.startsWith('#')) continue;
      final rs = l.runes.toList();
      if (rs.length != 2) continue; // 每行两字：繁+简（兼容非 BMP 字符）
      final t = rs[0];
      final s = rs[1];
      t2s[t] = s;
      s2t.putIfAbsent(s, () => t); // 简→繁取首个（多对一取最常用）
    }
    return S2T._(t2s, s2t);
  }

  int t2sCount() => _t2s.length;
  int s2tCount() => _s2t.length;

  static int _utf8Len(int r) =>
      r < 0x80 ? 1 : (r < 0x800 ? 2 : (r < 0x10000 ? 3 : 4));

  /// 搜索归一化：繁→简、ASCII 小写。用于索引与查询的统一空间。
  /// 不变式：归一化不改变 UTF-8 字节长度（繁简汉字均 3 字节；
  /// 若映射会改变字节数，如 '・'→'·'，则放弃映射保持原字），
  /// 从而归一化标题 blob 与原文 blob 共享同一套 offset/len。
  String normalize(String s) {
    final sb = StringBuffer();
    for (final r in s.runes) {
      final m = _t2s[r];
      if (m != null && _utf8Len(m) == _utf8Len(r)) {
        sb.writeCharCode(m);
      } else if (r >= 0x41 && r <= 0x5A) {
        sb.writeCharCode(r + 0x20);
      } else {
        sb.writeCharCode(r);
      }
    }
    return sb.toString();
  }

  /// 是否含有繁体字（映射表键集中的字）。用于查重时优先保留简体名文件。
  bool hasTraditional(String s) {
    for (final r in s.runes) {
      if (_t2s.containsKey(r)) return true;
    }
    return false;
  }

  /// 简→繁（取规范繁体），用于全文扫描时展开查询变体。
  String toTraditional(String s) {
    final sb = StringBuffer();
    for (final r in s.runes) {
      final m = _s2t[r];
      sb.writeCharCode(m ?? r);
    }
    return sb.toString();
  }
}
