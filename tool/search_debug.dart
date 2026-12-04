/// 临时调试：打印 quickSearch 全部命中，验证望庐山瀑布/水调歌头是否被 120 上限截断。
import 'dart:io';

import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/s2t.dart';
import 'package:gs_reader/data/search_service.dart';

void main() async {
  final s2t = S2T.fromMapText(await File('assets/s2t_map.txt').readAsString());
  final bytes = await File('assets/poetry.pack').readAsBytes();
  final reader = await GspkReader.loadFromBytes(bytes, s2t: s2t);
  final search = SearchService(reader, s2t);
  for (final q in ['望庐山瀑布', '水调歌头', '登高', '清明', '满江红']) {
    final hits = search.quickSearch(q);
    var found = -1;
    final sb = StringBuffer();
    for (final h in hits) {
      final t = reader.titleAt(h.index);
      final a = reader.authorAt(h.index);
      sb.writeln('  titleHit=${h.titleHit} authorHit=${h.authorHit} $t - $a');
      if (found < 0 && a == '李白' || a == '杜甫' || a == '杜牧' || a == '岳飞' || a == '苏轼') found = h.index;
    }
    print('== $q: hits=${hits.length} targetFound=${found >= 0}');
    print(sb.toString().split('\n').take(6).join('\n'));
    final tail = sb.toString().trimRight().split('\n');
    if (tail.length > 6) print(tail.sublist(tail.length - 3).join('\n'));
  }
}