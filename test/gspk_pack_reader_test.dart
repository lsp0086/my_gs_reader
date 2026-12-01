/// GSPK 打包↔读取端到端单测：小样本语料构建 pack，验证读取、跨 chunk、繁简互查、注释切分。
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/s2t.dart';
import 'package:gs_reader/data/search_service.dart';

import '../tool/poetry_pack/packer_core.dart';

const _kTinyChunk = 256; // 强制小 chunk 触发跨块读取

const _s2tSample = '''
陣阵
圖图
曉晓
風风
來来
覺觉
處处
聞闻
聲声
鳥鸟
橋桥
''';

// 语料内容故意让「静夜思」正文跨越多个 256B chunk。
const _longPoemLines = [
  '春江潮水连海平，海上明月共潮生。',
  '滟滟随波千万里，何处春江无月明！',
  '江流宛转绕芳甸，月照花林皆似霰；',
  '空里流霜不觉飞，汀上白沙看不见。',
  '江天一色无纤尘，皎皎空中孤月轮。',
  '江畔何人初见月？江月何年初照人？',
  '人生代代无穷已，江月年年望相似。',
];

List<CorpusItem> _fixture() => [
      CorpusItem('全唐诗', '春曉', '孟浩然', ['春眠不覺曉，處處聞啼鳥。', '夜來風雨聲，花落知多少。']),
      CorpusItem('全唐诗', '静夜思', '李白', _longPoemLines),
      CorpusItem('宋词', '水调歌头', '苏轼', ['明月几时有？把酒问青天。', '不知天上宫阙，今夕是何年。']),
      CorpusItem(
        '五代诗词',
        '应天长·一钩初月临妆镜',
        '李璟',
        ['一钩初月临妆镜，蝉鬓凤钗慵不整。'],
        ['初月--新月，一说指愁眉。', '蝉鬓--古代妇女的一种发式。'],
      ),
    ];

Future<(GspkReader, S2T, List<CorpusItem>)> _build() async {
  final s2t = S2T.fromMapText(_s2tSample);
  final items = _fixture();
  final pack = buildPackBytes(items, s2t, chunkSize: _kTinyChunk);
  final reader = await GspkReader.loadFromBytes(pack, s2t: s2t);
  return (reader, s2t, items);
}

void main() {
  late GspkReader reader;
  late S2T s2t;
  late List<CorpusItem> items;

  setUpAll(() async {
    (reader, s2t, items) = await _build();
  });

  test('条目数与集合', () {
    expect(reader.itemCount, 4);
    expect(reader.collectionCount, 3);
    expect(reader.collections, containsAll(['全唐诗', '宋词', '五代诗词']));
    final tang = reader.itemsOfCollection(reader.collections.indexOf('全唐诗'));
    expect(tang.length, 2);
  });

  test('原文往返一致（含跨 chunk 长文）', () {
    for (var i = 0; i < items.length; i++) {
      final poem = reader.readPoem(i);
      expect(poem.title, items[i].title, reason: 'title #$i');
      expect(poem.author, items[i].author, reason: 'author #$i');
      expect(poem.paragraphs, items[i].paragraphs, reason: 'paragraphs #$i');
    }
  });

  test('繁体查询命中（标题归一化）', () {
    final search = SearchService(reader, s2t);
    // 输入简体「春晓」→ 命中繁体标题「春曉」。
    final hits = search.quickSearch('春晓');
    expect(hits, isNotEmpty);
    expect(reader.titleAt(hits.first.index), '春曉');
  });

  test('作者即时搜索', () {
    final search = SearchService(reader, s2t);
    final hits = search.quickSearch('李白');
    expect(hits, isNotEmpty);
    expect(reader.authorAt(hits.first.index), '李白');
  });

  test('全文搜索：简体查询命中繁体正文', () async {
    final search = SearchService(reader, s2t);
    final hits = await search.fullTextSearch('春眠不觉晓');
    expect(hits, isNotEmpty);
    expect(reader.titleAt(hits.first), '春曉');
  });

  test('全文搜索：跨 chunk 长句命中', () async {
    final search = SearchService(reader, s2t);
    final hits = await search.fullTextSearch('江月何年初照人');
    expect(hits, isNotEmpty);
    expect(reader.titleAt(hits.first), '静夜思');
  });

  test('注释哨兵切分', () {
    final poem = reader.readPoem(3); // 五代诗词条目
    expect(poem.notes.length, 2);
    expect(poem.notes.first, contains('新月'));
  });

  test('随机一首仍能正确读取', () {
    final poem = reader.randomPoem(seed: 7);
    expect(poem.paragraphs, isNotEmpty);
    expect(utf8.encode(poem.title), isNotEmpty);
  });

  test('去重：繁简同一首只保留一篇', () {
    final stats = PackStats();
    final out = dedupAndSort([
      CorpusItem('全唐诗', '春曉', '孟浩然', ['春眠不覺曉，處處聞啼鳥。', '夜來風雨聲，花落知多少。']),
      CorpusItem('宋诗', '春晓', '孟浩然', ['春眠不觉晓，处处闻啼鸟。', '夜来风雨声，花落知多少。']),
    ], stats, s2t);
    expect(out.length, 1);
    expect(stats.duplicates, 1);
  });

  test('去重：同文跨集合只保留一篇（保留先到者）', () {
    final stats = PackStats();
    final out = dedupAndSort([
      CorpusItem('网络拾遗', '夏日绝句', '李清照', ['生当作人杰，死亦为鬼雄。', '至今思项羽，不肯过江东。']),
      CorpusItem('宋诗', '夏日绝句', '李清照', ['生当作人杰，死亦为鬼雄。', '至今思项羽，不肯过江东。']),
    ], stats, s2t);
    expect(out.length, 1);
    expect(out.single.collection, '网络拾遗');
    expect(stats.duplicates, 1);
  });

  test('去重：同文无注/有注版本保留有注版本', () {
    final stats = PackStats();
    final out = dedupAndSort([
      CorpusItem('全唐诗', '州橋', '范成大', ['州桥南北是天街，父老年年等驾回。', '忍泪失声询使者，几时真有六军来？']),
      CorpusItem('宋诗', '州桥', '范成大', ['州桥南北是天街，父老年年等驾回。', '忍泪失声询使者，几时真有六军来？'],
          ['州桥即天汉桥，横跨汴河。']),
    ], stats, s2t);
    expect(out.length, 1);
    expect(out.single.collection, '宋诗'); // 注本更全，改留有注版本
    expect(out.single.notes.length, 1);
    expect(stats.duplicates, 1);
  });

  test('去重：正文不同的同题诗不去重', () {
    final stats = PackStats();
    final out = dedupAndSort([
      CorpusItem('全唐诗', '绝句', '杜甫', ['两个黄鹂鸣翠柳，一行白鹭上青天。']),
      CorpusItem('全唐诗', '绝句', '杜甫', ['迟日江山丽，春风花草香。']),
    ], stats, s2t);
    expect(out.length, 2);
    expect(stats.duplicates, 0);
  });
}
