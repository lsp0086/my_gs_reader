/// 批量导入匹配单测：小样本语料构建 pack → PoemMatcher 行解析与评分。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/poem_matcher.dart';
import 'package:gs_reader/data/s2t.dart';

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
      CorpusItem('宋词', '六州歌头·少年侠气', '贺铸',
          ['少年侠气，交结五都雄。', '肝胆洞。']),
      CorpusItem('宋词', '六州歌头·长淮望断', '张孝祥',
          ['长淮望断，关塞莽然平。', '征尘暗。']),
      CorpusItem('全唐诗', '题龙阳县青草湖', '唐温如',
          ['西风吹老洞庭波，', '一夜湘君白发多。']),
      CorpusItem('宋词', '浣溪沙·闺情', '李清照',
          ['绣面芙蓉一笑开。', '斜飞宝鸭衬香腮。']),
      CorpusItem('宋词', '浣溪沙·春情', '李清照',
          ['淡荡春光寒食天，', '玉炉沉水袅残烟。']),
      CorpusItem('宋词', '浣溪沙·湖上', '张先',
          ['湖上，闲望。', '雨萧萧。']),
      CorpusItem('宋诗', '雪梅 其二', '卢梅坡',
          ['有梅无雪不精神，有雪无诗俗了人。']),
      CorpusItem('宋诗', '雪梅 其一', '卢梅坡',
          ['梅雪争春未肯降，骚人搁笔费评章。']),
      CorpusItem('全唐诗', '静夜思', '李白',
          ['床前明月光，疑是地上霜。', '举头望明月，低头思故乡。']),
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

  PoemMatchResult one(PoemMatcher m, String title, [String? author]) =>
      m.matchOne(ParsedLine(
          raw: author == null ? title : '$title $author',
          title: title,
          author: author));

  group('parseLines 行解析', () {
    test('单空格：末段为作者', () {
      final m = PoemMatcher(reader, s2t);
      final lines = m.parseLines('青玉案·元夕 辛弃疾');
      expect(lines.single.title, '青玉案·元夕');
      expect(lines.single.author, '辛弃疾');
    });

    test('tab 与破折号分隔', () {
      final m = PoemMatcher(reader, s2t);
      final lines = m.parseLines('长恨歌——白居易\n浣溪沙·闺情\t李清照');
      expect(lines[0].title, '长恨歌');
      expect(lines[0].author, '白居易');
      expect(lines[1].author, '李清照');
    });

    test('无作者整行为标题（标题含间隔号不拆）', () {
      final m = PoemMatcher(reader, s2t);
      final lines = m.parseLines('雪梅其二');
      expect(lines.single.title, '雪梅其二');
      expect(lines.single.author, isNull);
    });

    test('无空格含间隔号：后段命中作者集合才拆分', () {
      final m = PoemMatcher(reader, s2t);
      final lines = m.parseLines('静夜思·李白');
      expect(lines.single.title, '静夜思');
      expect(lines.single.author, '李白');
    });

    test('去书名号与行首序号', () {
      final m = PoemMatcher(reader, s2t);
      final lines = m.parseLines('1. 《静夜思》李白');
      expect(lines.single.title, '静夜思');
      expect(lines.single.author, '李白');
    });

    test('空行跳过、多行解析', () {
      final m = PoemMatcher(reader, s2t);
      final lines = m.parseLines('\n青玉案·元夕 辛弃疾\n\n雪梅其二\n');
      expect(lines.length, 2);
    });
  });

  group('matchOne 匹配评分', () {
    test('词牌·副题精确命中（作者确认）→ autoSelected', () {
      final m = PoemMatcher(reader, s2t);
      final r = one(m, '青玉案·元夕', '辛弃疾');
      expect(r.status, LineStatus.autoSelected);
      expect(r.selected!.title, '青玉案·元夕');
      expect(r.selected!.collection, '宋词');
    });

    test('裸词牌查询命中 词牌·副题（作者区分）→ autoSelected', () {
      final m = PoemMatcher(reader, s2t);
      final r = one(m, '六州歌头', '贺铸');
      expect(r.status, LineStatus.autoSelected);
      expect(r.selected!.title, '六州歌头·少年侠气');
    });

    test('同名同作者多首 → ambiguous 但最佳候选正确', () {
      final m = PoemMatcher(reader, s2t);
      final r = one(m, '浣溪沙·闺情', '李清照');
      expect(r.status, LineStatus.ambiguous);
      expect(r.selected!.title, '浣溪沙·闺情');
    });

    test('无作者行：首句区分 其一/其二 → autoSelected', () {
      final m = PoemMatcher(reader, s2t);
      final r = one(m, '雪梅其二');
      expect(r.status, LineStatus.autoSelected);
      expect(r.selected!.title, '雪梅 其二');
    });

    test('作者别名表（唐温如=唐珙）', () {
      final m = PoemMatcher(reader, s2t);
      final r = one(m, '题龙阳县青草湖', '唐温如');
      expect(r.status, LineStatus.autoSelected);
      expect(r.selected!.author, '唐温如');
    });

    test('错字容错（静夜思→静夜思少字/错字模糊）', () {
      final m = PoemMatcher(reader, s2t);
      final r = one(m, '静夜思路'); // 多一字
      expect(r.status, isNot(LineStatus.notFound));
      expect(r.selected!.title, '静夜思');
    });

    test('完全无匹配 → notFound', () {
      final m = PoemMatcher(reader, s2t);
      final r = one(m, '不存在的诗篇', '佚名');
      expect(r.status, LineStatus.notFound);
    });
  });

  group('matchAll 批量', () {
    test('批量与单行结果一致', () async {
      final m = PoemMatcher(reader, s2t);
      final lines = m.parseLines('青玉案·元夕 辛弃疾\n雪梅其二');
      final results = await m.matchAll(lines);
      expect(results.length, 2);
      expect(results[0].status, LineStatus.autoSelected);
      expect(results[1].status, LineStatus.autoSelected);
      expect(results[1].selected!.title, '雪梅 其二');
    });
  });
}
