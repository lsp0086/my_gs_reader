/// 主搜索模糊回退单测：子串零命中 → 标题相似度匹配。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/s2t.dart';
import 'package:gs_reader/data/search_service.dart';

import '../tool/poetry_pack/packer_core.dart';

const _s2tSample = '''
陣阵
圖图
曉晓
風风
來来
''';

List<CorpusItem> _fixture() => [
      CorpusItem('宋词', '青玉案·元夕', '辛弃疾',
          ['东风夜放花千树。', '更吹落、星如雨。']),
      CorpusItem('宋词', '青玉案·一年春事', '章良能',
          ['一年春事都来几。', '三春过了。']),
      CorpusItem('全唐诗', '静夜思', '李白',
          ['床前明月光，疑是地上霜。']),
    ];

Future<(GspkReader, S2T)> _build() async {
  final s2t = S2T.fromMapText(_s2tSample);
  final pack = buildPackBytes(_fixture(), s2t, chunkSize: 1024);
  final reader = await GspkReader.loadFromBytes(pack, s2t: s2t);
  return (reader, s2t);
}

void main() {
  late GspkReader reader;
  late S2T s2t;

  setUpAll(() async {
    (reader, s2t) = await _build();
  });

  test('子串零命中 → 模糊回退命中且 isFuzzy=true', () {
    final search = SearchService(reader, s2t);
    final hits = search.quickSearch('青玉安'); // 「案」误作「安」
    expect(hits, isNotEmpty);
    expect(hits.any((h) => h.isFuzzy), isTrue);
    final hit = hits.first;
    expect(reader.titleAt(hit.index), '青玉案·元夕');
  });

  test('单字查询不触发模糊回退', () {
    final search = SearchService(reader, s2t);
    final hits = search.quickSearch('安'); // 1 字：无子串命中也不模糊
    expect(hits, isEmpty);
    expect(hits.any((h) => h.isFuzzy), isFalse);
  });

  test('子串命中时不走模糊（正常结果无 isFuzzy）', () {
    final search = SearchService(reader, s2t);
    final hits = search.quickSearch('青玉案');
    expect(hits, isNotEmpty);
    expect(hits.any((h) => h.isFuzzy), isFalse);
    expect(hits.length, 2);
  });

  test('完全不相干查询 → 模糊也无结果', () {
    final search = SearchService(reader, s2t);
    final hits = search.quickSearch('煮酒论英雄');
    expect(hits, isEmpty);
  });
}
