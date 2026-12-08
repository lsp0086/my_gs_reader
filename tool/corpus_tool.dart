/// 语料维护 CLI：多首拆分 / 朝代归类 / 繁体转简体 / 注释补写 / 缺失清单 /
/// 全库查重去重（繁简、跨集合、同文不同题、异名同文）、同题查重去重
/// （先列同题清单再比正文，异文收敛到最主流版本）、同名副标题补写
/// （精选表 + 同作者同基题跨集合自动加首句副题 + 蒙学格式修复）。
///
/// 用法：
/// ```
/// dart run tool/corpus_tool.dart split     [--root chinese-poetry] [--dry-run]
/// dart run tool/corpus_tool.dart classify  [--root chinese-poetry] [--dry-run]
/// dart run tool/corpus_tool.dart tosimp    [--root chinese-poetry] [--dry-run]
/// dart run tool/corpus_tool.dart apply-notes --from notes.jsonl [--dry-run]
/// dart run tool/corpus_tool.dart list-missing [--root chinese-poetry]
/// dart run tool/corpus_tool.dart dedup    [--root chinese-poetry] [--out report.txt] [--coll 全唐诗,...] [--delete] [--dry-run]
/// dart run tool/corpus_tool.dart dedup-title [--root chinese-poetry] [--out report.txt] [--delete] [--dry-run]
/// dart run tool/corpus_tool.dart subtitle [--root chinese-poetry] [--out report.txt] [--no-auto] [--dry-run]
/// ```
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:gs_reader/data/s2t.dart';

/// 作者 → 朝代（分类依据）。不在表内的作者（佚名 / 媒体衍生等）不迁移，
/// 留在 网络拾遗。
const Map<String, String> kAuthorDynasty = {
  // 先秦
  '西王母': '先秦', '周穆王': '先秦', '宁戚': '先秦', '赵简子夫人': '先秦',
  '孔子': '先秦',
  // 汉 / 魏晋南北朝（含隋）
  '刘邦': '汉魏六朝', '刘彻': '汉魏六朝', '李延年': '汉魏六朝', '戚夫人': '汉魏六朝',
  '刘细君': '汉魏六朝', '苏武': '汉魏六朝', '李陵': '汉魏六朝', '蔡琰': '汉魏六朝',
  '孔融': '汉魏六朝', '虞姬': '汉魏六朝', '梁鸿': '汉魏六朝', '汉乐府': '汉魏六朝',
  '刘去': '汉魏六朝', '刘胥': '汉魏六朝', '刘旦': '汉魏六朝', '刘弗陵': '汉魏六朝',
  '华容夫人': '汉魏六朝', '司马相如': '汉魏六朝', '司马迁': '汉魏六朝',
  '司马懿': '汉魏六朝', '王通': '汉魏六朝', '高允生': '汉魏六朝',
  '鲍照': '汉魏六朝', '曹丕': '汉魏六朝', '嵇康': '汉魏六朝', '左思': '汉魏六朝',
  '潘岳': '汉魏六朝', '陆机': '汉魏六朝', '张华': '汉魏六朝', '傅玄': '汉魏六朝',
  '陶渊明': '汉魏六朝', '谢灵运': '汉魏六朝', '郭璞': '汉魏六朝',
  '胡太后': '汉魏六朝', '魏收': '汉魏六朝', '沈炯': '汉魏六朝', '陆瑜': '汉魏六朝',
  '张融': '汉魏六朝', '萧衍': '汉魏六朝', '萧纲': '汉魏六朝', '陈叔宝': '汉魏六朝',
  '萧捴': '汉魏六朝', '王台卿': '汉魏六朝', '伍缉之': '汉魏六朝',
  '孔仲智': '汉魏六朝', '王金珠': '汉魏六朝', '释宝月': '汉魏六朝',
  '刘骏': '汉魏六朝', '范静妻沈氏（沈满愿）': '汉魏六朝', '包明月': '汉魏六朝',
  '刘友': '汉魏六朝', '萧纲（梁简文帝）': '汉魏六朝', '陈叔宝（陈后主）': '汉魏六朝',
  // 唐
  '李白': '唐', '杜甫': '唐', '白居易': '唐', '杜牧': '唐', '贾岛': '唐',
  '张九龄': '唐', '王昌龄': '唐', '崔颢': '唐', '戴叔伦': '唐', '刘方平': '唐',
  '崔郊': '唐', '朱庆馀': '唐', '西鄙人': '唐', '唐玄宗': '唐', '李邕': '唐',
  '萧翼': '唐', '契此': '唐', '杨泰师': '唐', '鸟窠道林禅师': '唐',
  '释神会': '唐', '释智严': '唐', '释悟真': '唐',
  // 五代
  '韦庄': '五代', '翁宏': '五代',
  // 宋
  '苏轼': '宋', '欧阳修': '宋', '苏舜钦': '宋', '杨万里': '宋', '范成大': '宋',
  '邵雍': '宋', '李清照': '宋', '秦观': '宋', '姜夔': '宋', '周邦彦': '宋',
  '贺铸': '宋', '晏几道': '宋', '柳永': '宋', '张炎': '宋', '叶绍翁': '宋',
  '蒋兴祖女': '宋', '苏麟': '宋', '张在': '宋', '罗公升': '宋', '朱服': '宋',
  '赵佶': '宋', '赵普（旧题）': '宋',
  // 辽 / 金（独立集合）
  '萧观音': '辽', '寺公大师': '辽',
  '吴激': '金', '蔡松年': '金', '段克己': '金', '段成己': '金', '元好问': '金',
  // 元
  '丘处机': '元', '张养浩': '元', '萨都剌': '元', '白朴': '元', '管道升': '元',
  '张可久': '元', '王和卿': '元', '杨维桢': '元', '虞集': '元',
  '耶律楚材': '元', '刘因': '元', '王冕': '元',
  // 明
  '于谦': '明', '唐寅': '明', '高启': '明', '汤显祖': '明', '吴承恩': '明',
  '施耐庵': '明', '兰陵笑笑生': '明', '杨基': '明', '冯小青': '明',
  '张三丰': '明', '洪应明': '明', '钱福': '明', '金銮': '明',
  '夏完淳': '明', '陈子龙': '明', '王磐': '明',
  // 清
  '曹雪芹': '清', '吴敬梓': '清', '孔尚任': '清', '朱彝尊': '清',
  '陈维崧': '清', '顾贞观': '清', '张惠言': '清', '蒋春霖': '清',
  '文廷式': '清', '王士祯': '清', '屈大均': '清', '顾炎武': '清',
  '黄景仁': '清', '龚自珍': '清', '吴伟业': '清', '郑燮': '清',
  '袁枚': '清', '高鼎': '清', '张煌言': '清', '徐宗干': '清',
  '吴庆坻': '清', '仓央嘉措': '清', '艳雪': '清', '何钱': '清',
  '龚元超': '清', '吕霜': '清',
  // 近现代（1840— ）
  '梁启超': '近现代', '苏曼殊': '近现代', '李叔同': '近现代',
  '王国维': '近现代', '谭嗣同': '近现代', '秋瑾': '近现代',
  '黄遵宪': '近现代', '丘逢甲': '近现代', '于右任': '近现代',
  '毛泽东': '近现代', '鲁迅': '近现代',
  // 当代（含网络媒体衍生作品，无朝代可归）
  '顾城': '近现代', '北岛': '近现代', '舒婷': '近现代', '食指': '近现代',
  '海子': '近现代', '徐志摩': '近现代', '戴望舒': '近现代',
  '卞之琳': '近现代', '艾青': '近现代', '郁达夫': '近现代',
  '余光中': '近现代', '黄霑': '近现代',
  // 虚构作品/媒体衍生（仙剑奇侠传、夏达、叶迷、周木楠、庹小新、Priest、
  // 烽火戏诸侯、何晓道）无真实作者朝代，不入映射表，留在网络拾遗。
};

/// 元散曲宫调前缀（命中即入 元曲 集合）。
const List<String> kQuTones = [
  '中吕·',
  '仙吕·',
  '南吕·',
  '正宫·',
  '越调·',
  '双调·',
  '商调·',
  '黄钟·',
  '般涉·',
  '大石·',
  '歇指·',
  '高平·',
  '角调·',
  '道宫·',
  '宫调·',
];

/// 元曲集合显式收录（非宫调前缀但确定是散曲/杂剧）。
/// 注意：风入松、满江红等词牌与曲牌重名，词牌作品（如虞集《风入松》、
/// 萨都剌《满江红》）按「词」的归类处理（清→清诗），不在此列。
const Map<String, String> kQuExplicit = {
  '朝天子·咏喇叭': '朝天子·咏喇叭',
  '人月圆·山中书事': '人月圆·山中书事',
  '卖花声·怀古（二首）': '卖花声·怀古（二首）',
  '山坡羊·骊山怀古': '山坡羊·骊山怀古',
};

/// 宋词集合补充词牌（宋词目录词牌表中缺录，如姜夔自度曲）。
const Set<String> kCiExtra = {'杏花天影'};

/// 词补写注释的精选集合（不含上游大数据集合）。
const List<String> kCuratedCollections = [
  '五代诗词',
  '宋诗',
  '元诗',
  '明诗',
  '清诗',
  '金诗',
  '辽诗',
  '汉魏六朝诗',
  '曹操诗集',
  '水墨唐诗',
  '纳兰性德',
  '近现代诗',
  '古诗十九首',
  '古逸歌谣',
];

final RegExp _labelRe = RegExp(r'^([^：:]{1,20})[：:]\s*(.+)$', dotAll: true);
final RegExp _numLabelRe = RegExp(r'^其[一二三四五六七八九十]+$');
final RegExp _groupNumRe = RegExp(r'^(.+·)其[一二三四五六七八九十]+$');
final RegExp _countSuffixRe = RegExp(r'（[^）]*(?:首|选|全帙|俱全)[^）]*）$');

/// 标题里的「（N首）/（…N曲）」计数后缀（无段标签的组诗用）。
final RegExp _countNRe = RegExp(
  r'（[^）]*?([0-9]{1,3}|[一二三四五六七八九十]{1,3})\s*(首|曲)[^）]*）$',
);
final RegExp _inlineZhiRe = RegExp(r'（之[一二三四五六七八九十]+）');

/// 中文数字 → int（≤99）。
int _cnNum(String s) {
  const d = {
    '零': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
    '十': 10,
  };
  if (int.tryParse(s) != null) return int.parse(s);
  if (s.length == 1) return d[s] ?? -1;
  if (s.startsWith('十')) return 10 + (d[s[1]] ?? 0);
  if (s.endsWith('十')) return (d[s[0]] ?? 0) * 10;
  if (s.length == 2) return (d[s[0]] ?? 0) * 10 + (d[s[1]] ?? 0);
  return -1;
}

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
      '用法: dart run tool/corpus_tool.dart '
      '<split|classify|tosimp|apply-notes|list-missing|dedup> '
      '[--root chinese-poetry] [--dry-run]',
    );
    exit(1);
  }
  final argv = [...args];
  final cmd = argv.removeAt(0);
  final flags = <String, String>{};
  for (var i = 0; i < argv.length; i++) {
    if (argv[i].startsWith('--')) {
      final key = argv[i].substring(2);
      // 布尔旗标（--dry-run/--delete）无值：下一项仍是旗标时取空串，
      // 避免布尔旗标吞掉随后的 --out/--from 等取值旗标。
      final hasValue = i + 1 < argv.length && !argv[i + 1].startsWith('--');
      flags[key] = hasValue ? argv[++i] : '';
    }
  }
  final root = flags['root'] ?? 'chinese-poetry';
  final dryRun = flags.containsKey('dry-run');
  switch (cmd) {
    case 'split':
      _cmdSplit(root, dryRun);
    case 'classify':
      _cmdClassify(root, dryRun);
    case 'tosimp':
      _cmdTosimp(root, dryRun);
    case 'apply-notes':
      _cmdApplyNotes(root, flags['from'] ?? '', dryRun);
    case 'list-missing':
      _cmdListMissing(root, flags['out'] ?? '');
    case 'dedup':
      _cmdDedup(
        root,
        flags['out'] ?? 'dedup_report.txt',
        flags['coll'] ?? '',
        flags.containsKey('delete'),
        dryRun,
      );
    case 'dedup-title':
      _cmdDedupTitle(
        root,
        flags['out'] ?? 'dedup_title_report.txt',
        flags.containsKey('delete'),
        dryRun,
      );
    case 'subtitle':
      _cmdSubtitle(
        root,
        flags['out'] ?? 'subtitle_report.txt',
        flags.containsKey('no-auto'),
        dryRun,
      );
    default:
      stderr.writeln('未知命令: $cmd');
      exit(1);
  }
}

// ---- 公共工具 ----

List<File> _scanJson(String root) {
  final files = <File>[];
  for (final e in Directory(
    root,
  ).listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final name = e.uri.pathSegments.last;
    if (name.startsWith('.') || name.startsWith('author')) continue;
    if (!name.endsWith('.json')) continue;
    files.add(e);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  return files;
}

String _rel(String root, String path) => path.substring(root.length + 1);

/// 以 2 空格缩进、确保中文不转义写回（与现有语料文件一致，无尾随换行）。
void _writeJson(String path, Object? data) {
  File(path).writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(data),
    encoding: utf8,
  );
}

bool _hasNotes(dynamic o) {
  if (o is! Map) return false;
  final n = o['notes'];
  return n is List && n.any((e) => e is String && e.trim().isNotEmpty);
}

// ---- split ----

String dirFor(File f) => f.parent.path;

/// 1→一、11→十一（分首编号）。
String _cnIndex(int n) {
  const d = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十'];
  if (n <= 0) return '零';
  if (n < 10) return d[n];
  if (n == 10) return '十';
  if (n < 20) return '十${d[n - 10]}';
  final tens = n ~/ 10;
  final ones = n % 10;
  return '${d[tens]}十${ones == 0 ? '' : d[ones]}';
}

/// 由组诗基题与段标签生成分首标题：
/// 其一 →「基题 其一」；携美姬湖上·其一 →「基题·携美姬湖上 其一」；
/// 春 →「基题·春」。
String _partTitle(String base, String label) {
  if (_numLabelRe.hasMatch(label)) return '$base $label';
  final g = _groupNumRe.firstMatch(label);
  if (g != null) {
    final group = g.group(1)!.substring(0, g.group(1)!.length - 1);
    final num = label.substring(g.group(1)!.length);
    return '$base·$group $num';
  }
  return '$base·$label';
}

void _cmdSplit(String root, bool dryRun) {
  var files = 0, parts = 0;
  for (final f in _scanJson(root)) {
    final data = json.decode(f.readAsStringSync(encoding: utf8));
    if (data is! Map) continue;
    final rawParas = data['paragraphs'] ?? data['content'];
    if (rawParas is! List || rawParas.length < 2) continue;
    final paras = rawParas.whereType<String>().toList();
    if (paras.length != rawParas.length || paras.length < 2) continue;
    final title = (data['title'] as String?) ?? '';
    final author = (data['author'] as String?) ?? '';

    // 触发条件：无段标签，但标题带「（N首）/（…N曲）」且 N 恰为段数
    //（南朝乐府/敦煌联章「一曲一段」）；N 与段数不符（一首折两段等）不拆。
    final cm = _countNRe.firstMatch(title);
    if (cm != null) {
      final n = _cnNum(cm.group(1)!);
      // 段内联标记（之一）（其二）等 → 原文自带的编号碎片，不拆。
      var hasInline = false;
      for (final p in paras) {
        if (_inlineZhiRe.hasMatch(p)) {
          hasInline = true;
          break;
        }
      }
      if (n >= 2 && n == paras.length && !hasInline) {
        final base = title.substring(0, cm.start);
        final tmpNotes = data['notes'];
        var wrote = 0;
        for (var i = 0; i < paras.length; i++) {
          final partTitle = '$base 其${_cnIndex(i + 1)}';
          final name = (author.isEmpty || author == '佚名')
              ? partTitle
              : '$partTitle-$author';
          final outPath = '${dirFor(f)}/$name.json';
          if (File(outPath).existsSync()) {
            stderr.writeln('目标已存在，跳过: ${_rel(root, outPath)}');
            continue;
          }
          if (!dryRun) {
            _writeJson(outPath, <String, dynamic>{
              'title': partTitle,
              if (author.isNotEmpty) 'author': author,
              'paragraphs': [paras[i]],
              'notes': ?tmpNotes,
            });
          }
          wrote++;
          parts++;
        }
        if (wrote > 0 && !dryRun) f.deleteSync();
        if (wrote > 0) {
          files++;
          stdout.writeln(
            '拆分（计数） ${_rel(root, f.path)}: $title → $wrote 首'
            '${dryRun ? '（dry-run）' : ''}',
          );
        }
        continue;
      }
    }

    // 逐段解析「标签：正文」（其一：/ 春：…）。
    final labels = <String>[];
    final bodies = <String>[];
    var ok = true;
    for (final p in paras) {
      final m = _labelRe.firstMatch(p);
      if (m == null) {
        ok = false;
        break;
      }
      labels.add(m.group(1)!);
      bodies.add(m.group(2)!.trim());
    }
    if (!ok) continue;
    if (labels.length != paras.length) continue;
    // 触发条件：标题带「（N首）」计数后缀，或首段标签即「其一」。
    final firstIsNum = _numLabelRe.hasMatch(labels.first);
    final countSuffix = _countSuffixRe.hasMatch(title);
    if (!countSuffix && !firstIsNum) continue;
    // 非编号文件须有 ≥2 个不同命名标签（如 春/夏/秋/冬）。
    if (!firstIsNum && labels.toSet().length < 2) continue;
    final notes = data['notes'];
    final base = title.replaceFirst(_countSuffixRe, '');
    final dir = f.parent.path;
    var wrote = 0;
    for (var i = 0; i < labels.length; i++) {
      final label = labels[i];
      final partTitle = _partTitle(base, label);
      final name = author.isEmpty ? partTitle : '$partTitle-$author';
      final part = <String, dynamic>{
        'title': partTitle,
        if (author.isNotEmpty) 'author': author,
        'paragraphs': [bodies[i]],
        'notes': ?notes,
      };
      final outPath = '${'$dir/$name'}.json';
      if (File(outPath).existsSync()) {
        stderr.writeln('目标已存在，跳过: ${_rel(root, outPath)}');
        continue;
      }
      if (!dryRun) _writeJson(outPath, part);
      wrote++;
      parts++;
    }
    if (wrote > 0 && !dryRun) f.deleteSync();
    if (wrote > 0) {
      files++;
      stdout.writeln(
        '拆分 ${_rel(root, f.path)}: $title → $wrote 首'
        '${dryRun ? '（dry-run）' : ''}',
      );
    }
  }
  stdout.writeln(
    'split 完成: $files 个文件拆出 $parts 首${dryRun ? '（dry-run，未落盘）' : ''}',
  );
}

// ---- classify ----

void _cmdClassify(String root, bool dryRun) {
  final s2t = S2T.fromMapText(File('assets/s2t_map.txt').readAsStringSync());

  // 词牌/曲牌词汇：直接从既有集合文件名提取。
  final ciPai = <String>{};
  final quPai = <String>{};
  for (final f in _scanJson(root)) {
    final rel = _rel(root, f.path);
    final segs = rel.split('/');
    if (segs.length < 2) continue;
    final name = segs.last.replaceAll(RegExp(r'\.json$'), '');
    final first = name.split(RegExp(r'[-·]')).first;
    if (first.isEmpty) continue;
    if (segs.first == '宋词' || segs.first == '五代诗词') ciPai.add(first);
    if (segs.first == '元曲') quPai.add(first);
  }

  // 既有语料索引：归一化(title, author) → 文件路径（网络拾遗除外）。
  final index = <String, String>{};
  for (final f in _scanJson(root)) {
    final rel = _rel(root, f.path);
    if (rel.startsWith('网络拾遗/')) continue;
    final data = json.decode(f.readAsStringSync(encoding: utf8));
    final objs = data is List ? data : [data];
    for (final o in objs) {
      if (o is! Map) continue;
      final key = _dupKey(
        s2t,
        o['title'] as String? ?? '',
        o['author'] as String? ?? '',
      );
      index.putIfAbsent(key, () => f.path);
    }
  }

  final netDir = '$root/网络拾遗';
  if (!Directory(netDir).existsSync()) {
    stderr.writeln('没有 $netDir');
    return;
  }
  final moved = <String, int>{};
  var kept = 0, dupMerged = 0, dupDropped = 0;
  final unmapped = <String>{};
  for (final f
      in Directory(netDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.uri.pathSegments.last.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path))) {
    final data = json.decode(f.readAsStringSync(encoding: utf8));
    final objs = data is List ? data : [data];
    final title = (objs.first as Map)['title'] as String? ?? '';
    final author = (objs.first as Map)['author'] as String? ?? '';
    final dynasty = kAuthorDynasty[author];
    String collection;
    if (dynasty != null) {
      collection = _routeCollection(dynasty, title, author, ciPai, quPai);
    } else if (author == '佚名') {
      // 佚名篇：按题材/朝代关键词回退归类（网络流传伪托不迁）。
      final fb = _anonFallbackCollection(title, objs, f.path);
      if (fb == null) {
        kept++;
        unmapped.add(author);
        continue;
      }
      collection = fb;
    } else {
      kept++;
      unmapped.add(author);
      continue;
    }
    final key = _dupKey(s2t, title, author);
    final existing = index[key];
    final rel = _rel(root, f.path);
    if (existing != null) {
      // 同篇已在库：目标无注释而源有 → 合并；否则直接去重删除。
      final exData = json.decode(
        File(existing).readAsStringSync(encoding: utf8),
      );
      if (!_hasNotes(exData) && _hasNotes(objs.first)) {
        if (exData is Map && !dryRun) {
          exData['notes'] = (objs.first as Map)['notes'];
          _writeJson(existing, exData);
        }
        dupMerged++;
        stdout.writeln('合并注释 $rel → ${_rel(root, existing)}');
      } else {
        dupDropped++;
        stdout.writeln('去重删除 $rel（已有: ${_rel(root, existing)}）');
      }
      if (!dryRun) f.deleteSync();
      continue;
    }
    final targetDir = Directory('$root/$collection');
    if (!targetDir.existsSync() && !dryRun)
      targetDir.createSync(recursive: true);
    final dst = '${targetDir.path}/${f.uri.pathSegments.last}';
    if (File(dst).existsSync()) {
      stderr.writeln('目标同名文件已存在，跳过: $rel');
      continue;
    }
    if (!dryRun) {
      final r = Process.runSync('git', [
        'mv',
        rel,
        _rel(root, dst),
      ], workingDirectory: root);
      if (r.exitCode != 0) f.renameSync(dst); // 未跟踪文件回退普通移动
    }
    moved[collection] = (moved[collection] ?? 0) + 1;
    stdout.writeln('迁移 $rel → $collection${dryRun ? '（dry-run）' : ''}');
  }
  stdout.writeln(
    'classify 完成: 迁入 ${moved.entries.map((e) => '${e.key}×${e.value}').join(', ')}'
    '；合并 $dupMerged；去重删 $dupDropped；留网络拾遗 $kept',
  );
  if (unmapped.isNotEmpty) {
    stdout.writeln(
      '未映射作者（留在网络拾遗，共 ${unmapped.length} 人）: '
      '${unmapped.toList()..sort()}',
    );
  }
}

String _dupKey(S2T s2t, String title, String author) =>
    '${s2t.normalize(title)}\x1f${s2t.normalize(author)}';

/// 佚名篇回退归类：敦煌曲子→全唐诗；先秦歌谣→古逸歌谣；明俗曲→明诗；
/// 《水浒传》等小说引诗与唐铜官窑瓷诗→相应集合；网络伪托→null（留网络拾遗）；
/// 其余乐府/童谣→汉魏六朝诗。
String? _anonFallbackCollection(String title, List objs, String path) {
  final name = path.split('/').last;
  final notesText = () {
    final sb = StringBuffer();
    for (final o in objs) {
      if (o is Map && o['notes'] is List) {
        for (final n in o['notes'] as List) {
          if (n is String) sb.write(n);
        }
      }
    }
    return sb.toString();
  }();
  // 网络流传、无可靠出处 → 留网络拾遗。
  if (title.startsWith('断句·') || title.startsWith('鬼仙诗')) return null;
  if (title.startsWith('月儿弯弯照九州')) return null; // 江南童谣，断代存疑
  // 唐宋明清有可靠断代者。
  if (title.startsWith('君生我未生')) return '全唐诗'; // 唐长沙铜官窑瓷诗
  if (title.contains('水浒') || name.contains('水浒')) return '明诗';
  for (final k in const [
    '赤日炎炎似火烧',
    '浔阳楼反诗',
    '藏头诗·芦花丛里一扁舟',
    '打鱼一世蓼儿洼',
    '石碣村歌',
  ]) {
    if (title.contains(k)) return '明诗';
  }
  for (final k in const ['唐天宝中童谣', '唐武后时童谣']) {
    if (title.contains(k)) return '全唐诗';
  }
  // 明代俗曲（冯梦龙《山歌》/《挂枝儿》等）。
  for (final k in const ['挂枝儿', '劈破玉歌', '锁南枝', '驻云飞', '罗江怨', '山歌']) {
    if (title.startsWith(k) ||
        title.contains('·') && title.split('·').first == k) {
      return '明诗';
    }
  }
  // 先秦歌谣（周/春秋战国/楚/秦/晋国早年）。
  for (final k in const [
    '周初童谣',
    '周末时童谣',
    '楚昭王时童谣',
    '鲁国童谣',
    '晋献公时童谣',
    '晋惠公时童谣',
    '秦始皇歌',
  ]) {
    if (title.startsWith(k)) return '古逸歌谣';
  }
  // 敦煌曲子/佛教联章（十二时、五更转、百岁篇、云谣集杂曲子）。
  for (final k in const ['十二时', '五更转', '百岁篇']) {
    if (title.startsWith(k)) return '全唐诗';
  }
  // 敦煌歌辞的词牌作品（本库佚名词牌作品皆敦煌曲子词）。
  final head = title.split(RegExp(r'[·（]')).first;
  const dunhuangCiPai = [
    '倾杯乐',
    '凤归云',
    '内家娇',
    '拜新月',
    '抛球乐',
    '洞仙歌',
    '柳青娘',
    '喜秋天',
    '望江南',
    '破阵子',
    '定风波',
    '菩萨蛮',
    '浣溪沙',
    '生查子',
    '渔歌子',
    '竹枝子',
    '鹊踏枝',
    '天仙子',
  ];
  if (dunhuangCiPai.contains(head)) return '全唐诗';
  final dunhuang =
      notesText.contains('敦煌') ||
      notesText.contains('云谣') ||
      notesText.contains('吐鲁番') ||
      notesText.contains('伯希和') ||
      notesText.contains('斯四六〇');
  if (dunhuang) return '全唐诗';
  // 其余（南朝乐府、北朝民歌、历代童谣、汉魏乐府）→ 汉魏六朝诗。
  return '汉魏六朝诗';
}

/// 朝代 → 集合（词按词牌入宋词/五代诗词，散曲入元曲）。
String _routeCollection(
  String dynasty,
  String title,
  String author,
  Set<String> ciPai,
  Set<String> quPai,
) {
  final explicit = kQuExplicit[title] ?? kQuExplicit['$title-$author'];
  if (explicit != null) return '元曲';
  switch (dynasty) {
    case '先秦':
      return '古逸歌谣';
    case '汉魏六朝':
      return '汉魏六朝诗';
    case '唐':
      return '全唐诗';
    case '五代':
      return '五代诗词';
    case '宋':
      final head = title.split(RegExp(r'[·]')).first;
      final isCi =
          title.contains('·') &&
          (ciPai.contains(head) || kCiExtra.contains(head));
      return isCi ? '宋词' : '宋诗';
    case '辽':
      return '辽诗';
    case '金':
      return '金诗';
    case '元':
      if (kQuTones.any((t) => title.startsWith(t))) return '元曲';
      return '元诗';
    case '明':
      return '明诗';
    case '清':
      return '清诗';
    case '近现代':
      return '近现代诗';
    default:
      return '网络拾遗';
  }
}

// ---- tosimp ----

void _cmdTosimp(String root, bool dryRun) {
  final t2s = <int, int>{};
  for (final line in File('assets/s2t_map.txt').readAsLinesSync()) {
    final l = line.trim();
    if (l.isEmpty || l.startsWith('#')) continue;
    final rs = l.runes.toList();
    if (rs.length != 2) continue;
    t2s[rs[0]] = rs[1];
  }
  var changed = 0, total = 0, renamed = 0;
  for (final f in _scanJson(root)) {
    total++;
    final text = f.readAsStringSync(encoding: utf8);
    final converted = _toSimp(text, t2s);
    if (converted != text) {
      changed++;
      if (!dryRun) f.writeAsStringSync(converted, encoding: utf8);
    }
    // 文件名同步转简（git mv 保留历史；未跟踪文件用普通重命名）。
    final name = f.uri.pathSegments.last;
    final newName = _toSimp(name, t2s);
    if (newName != name) {
      final dst = '${f.parent.path}/$newName';
      if (!File(dst).existsSync()) {
        // 直接重命名（git 提交时会自动识别 rename，历史不断）。
        if (!dryRun) f.renameSync(dst);
        renamed++;
      } else {
        // 同名冲突：内容一致 → 删除重复（保留简体名文件）。
        final src = _toSimp(converted, t2s);
        if (src == _toSimp(File(dst).readAsStringSync(encoding: utf8), t2s)) {
          if (!dryRun) f.deleteSync();
          renamed++;
          stdout.writeln('同名重复，删除: ${_rel(root, f.path)}');
        } else {
          stderr.writeln('目标同名文件已存在且内容不同，跳过改名: ${_rel(root, f.path)}');
        }
      }
    }
  }
  stdout.writeln(
    'tosimp 完成: 扫描 $total 个文件，繁→简改写内容 $changed 个、'
    '改名 $renamed 个${dryRun ? '（dry-run，未落盘）' : ''}',
  );
}

String _toSimp(String s, Map<int, int> t2s) {
  final sb = StringBuffer();
  for (final r in s.runes) {
    sb.writeCharCode(t2s[r] ?? r);
  }
  return sb.toString();
}

// ---- apply-notes ----

void _cmdApplyNotes(String root, String from, bool dryRun) {
  if (from.isEmpty) {
    stderr.writeln('缺少 --from notes.jsonl');
    exit(1);
  }
  var wrote = 0, skipped = 0;
  for (final line in File(from).readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final obj = json.decode(line) as Map<String, dynamic>;
    final path = '$root/${obj['path']}';
    final notes = (obj['notes'] as List).cast<String>();
    final f = File(path);
    if (!f.existsSync()) {
      stderr.writeln('文件不存在: ${obj['path']}');
      skipped++;
      continue;
    }
    final data = json.decode(f.readAsStringSync(encoding: utf8));
    if (data is! Map) {
      stderr.writeln('非对象文件: ${obj['path']}');
      skipped++;
      continue;
    }
    if (_hasNotes(data)) {
      skipped++;
      continue; // 已有注释不覆盖
    }
    if (!dryRun) {
      data['notes'] = notes;
      // 可选：顺带补作者（如曹操诗集文件缺 author，展示与检索均按佚名）。
      final author = obj['author'];
      if (author is String &&
          author.isNotEmpty &&
          (data['author'] as String? ?? '').isEmpty) {
        data['author'] = author;
      }
      _writeJson(path, data);
    }
    wrote++;
  }
  stdout.writeln(
    'apply-notes 完成: 写入 $wrote 篇，跳过 $skipped 篇'
    '${dryRun ? '（dry-run，未落盘）' : ''}',
  );
}

// ---- list-missing ----

void _cmdListMissing(String root, String out) {
  final missing = <String>[];
  for (final f in _scanJson(root)) {
    final rel = _rel(root, f.path);
    final coll = rel.split('/').first;
    if (!kCuratedCollections.contains(coll)) continue;
    final data = json.decode(f.readAsStringSync(encoding: utf8));
    final objs = data is List ? data : [data];
    for (final o in objs) {
      if (o is Map && !_hasNotes(o)) missing.add(rel);
    }
  }
  missing.sort();
  stdout.writeln(missing.join('\n'));
  if (out.isNotEmpty) File(out).writeAsStringSync(missing.join('\n'));
  stderr.writeln('list-missing: ${missing.length} 篇无注释');
}

// ---- dedup ----

/// T3（异名同文）匹配所需的正文章节清洗后最少字符数，避免短句误判。
const int kDedupMinBody = 6;

/// 查重记录：一个 JSON 文件一条。
class _DupItem {
  _DupItem(this.path, this.rel, this.collection, this.hasNotes, this.keys);
  final String path;
  final String rel;
  final String collection;
  final bool hasNotes;

  /// 归一化 md5(hex)：[0] 标题+作者+正文；[1] 作者+正文；[2] 正文。
  final List<String?> keys;
}

class _DupGroup {
  _DupGroup(this.tier, this.members, this.winner);
  final int tier;
  final List<_DupItem> members;
  final _DupItem winner;
}

const List<String> _tierNames = [
  '完全重复（同标题+同作者+同正文，含繁简/跨集合/标点差异）',
  '同文不同题（同作者+同正文，标题不计）',
  '异名同文（同正文，作者不计）',
];

final RegExp _jsonExtRe = RegExp(r'\.json$');

bool _isCjkAlnum(int r) =>
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0xF900 && r <= 0xFAFF) ||
    r == 0x3007 ||
    (r >= 0x30 && r <= 0x39) ||
    (r >= 0x41 && r <= 0x5A) ||
    (r >= 0x61 && r <= 0x7A);

/// 正文/标题中的内联校勘夹注（如「(颦 一作：蹙)」），归一化前剔除，
/// 否则同篇仅因夹注有无即漏配。
final RegExp _inlineNoteRe = RegExp(
  r'[（(][^）)]{0,40}?(?:一作|一云|一本|或作|别本|又作|阙|闕|疑|待考|缺)[^）)]{0,40}?[)）]',
);

/// 常见异体/通假字（单字）→ 通用正字。仅用于查重归一，不影响语料内容与展示。
/// 校准依据：dedup_variants.json 3330 个相似组 difflib 对齐的替换对统计（count≥10），
/// 另据实测漏配案例补充（蜨→蝶、镫→灯）。
const Map<String, String> kVariantMap = {
  '閒': '闲',
  '祗': '只',
  '秪': '只',
  '祇': '只',
  '脩': '修',
  '綵': '彩',
  '疎': '疏',
  '鴈': '雁',
  '沈': '沉',
  '乾': '干',
  '崙': '仑',
  '劒': '剑',
  '煖': '暖',
  '隠': '隐',
  '開': '开',
  '猨': '猿',
  '彷': '仿',
  '徬': '彷',
  '畫': '画',
  '崧': '嵩',
  '埽': '扫',
  '於': '于',
  '惟': '唯',
  '慙': '惭',
  '著': '着',
  '飏': '扬',
  '櫂': '棹',
  '斲': '斫',
  '珮': '佩',
  '荅': '答',
  '飜': '翻',
  '媿': '愧',
  '已': '己',
  '盌': '碗',
  '翦': '剪',
  '阑': '栏',
  '樽': '尊',
  '罇': '尊',
  '堦': '阶',
  '皇': '凰',
  '鍾': '钟',
  '餘': '余',
  '鶑': '莺',
  '徧': '遍',
  '逕': '径',
  '彊': '强',
  '昇': '升',
  '旁': '傍',
  '嬾': '懒',
  '嗁': '啼',
  '齧': '啮',
  '槃': '盘',
  '隣': '邻',
  '髪': '发',
  '藁': '稿',
  '衒': '炫',
  '帏': '帷',
  '蜨': '蝶',
  '镫': '灯',
  '羣': '群',
  '囘': '回',
  '説': '说',
  '窓': '窗',
  '逈': '迥',
  '戰': '战',
  '願': '愿',
  '秖': '只',
  '嚬': '颦',
  '歛': '敛',
  '斂': '敛',
  '鏁': '锁',
  '蘃': '蕊',
  '蕋': '蕊',
  '敧': '欹',
  '巳': '己',
  '廻': '回',
  '遰': '递',
  '薰': '熏',
  '谿': '溪',
  '暎': '映',
  '羃': '幂',
  '隄': '堤',
  '幷': '并',
  '椀': '碗',
  '麤': '粗',
  '猒': '厌',
};

/// 双字异体短语（联绵词等）→ 通用写法。
const List<MapEntry<String, String>> kVariantPhrases = [
  MapEntry('裴回', '徘徊'),
  MapEntry('顦顇', '憔悴'),
  MapEntry('髣髴', '仿佛'),
  MapEntry('仿彿', '仿佛'),
  MapEntry('鞦韆', '秋千'),
  MapEntry('胡蝶', '蝴蝶'),
  MapEntry('蒲陶', '葡萄'),
  MapEntry('蒲桃', '葡萄'),
  MapEntry('瑠璃', '琉璃'),
  MapEntry('丁宁', '叮咛'),
  MapEntry('叮宁', '叮咛'),
  MapEntry('彷佛', '仿佛'),
  MapEntry('烂熳', '烂漫'),
  MapEntry('胡涂', '糊涂'),
];

final Map<int, int> _variantRunes = {
  for (final e in kVariantMap.entries) e.key.runes.first: e.value.runes.first,
};

/// 清洗归一化：繁→简 + 异体字折叠 + 去内联夹注/标点/空白后，
/// 仅保留汉字/字母/数字。
String _cleanNorm(S2T s2t, String s) {
  if (_inlineNoteRe.hasMatch(s)) s = s.replaceAll(_inlineNoteRe, '');
  final t = s2t.normalize(s);
  // 先折单字异体，再收敛双字联绵词变体（胡蜨→蜨→蝶→胡蝶→蝴蝶、
  // 仿佛→彷→仿→仿彿→仿彿→仿佛），两个阶段的产出互为对方的输入。
  final sb = StringBuffer();
  for (final r in t.runes) {
    final folded = _variantRunes[r];
    if (folded != null) {
      sb.writeCharCode(folded);
    } else if (_isCjkAlnum(r)) {
      sb.writeCharCode(r);
    }
  }
  var out = sb.toString();
  for (final e in kVariantPhrases) {
    out = out.replaceAll(e.key, e.value);
  }
  return out;
}

String _m5(String s) => md5.convert(utf8.encode(s)).toString();

class _ParsedPoem {
  _ParsedPoem(this.title, this.author, this.paragraphs, this.notes);
  final String title;
  final String author;
  final List<String> paragraphs;
  final List<String> notes;
}

/// 与打包器一致的字段解析（title→rhythmic→chapter→section→文件名；
/// paragraphs→content；notes 容错字符串按行拆）。
_ParsedPoem? _parsePoem(Object? o, String fallbackTitle) {
  if (o is! Map) return null;
  String? str(dynamic v) => v is String && v.trim().isNotEmpty ? v : null;
  final title =
      str(o['title']) ??
      str(o['rhythmic']) ??
      str(o['chapter']) ??
      str(o['section']) ??
      fallbackTitle;
  final author = str(o['author']) ?? '';
  final rawParas = o['paragraphs'] ?? o['content'];
  final paragraphs = <String>[];
  if (rawParas is List) {
    for (final p in rawParas) {
      if (p is String && p.trim().isNotEmpty) paragraphs.add(p.trim());
    }
  } else if (rawParas is String && rawParas.trim().isNotEmpty) {
    paragraphs.add(rawParas.trim());
  }
  if (paragraphs.isEmpty) return null;
  final notes = <String>[];
  final rawNotes = o['notes'];
  if (rawNotes is String && rawNotes.trim().isNotEmpty) {
    notes.addAll(
      rawNotes.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty),
    );
  } else if (rawNotes is List) {
    for (final n in rawNotes) {
      if (n is String && n.trim().isNotEmpty) notes.add(n.trim());
    }
  }
  return _ParsedPoem(title, author, paragraphs, notes);
}

/// 保留策略：有注释 > 简体名 > 相对路径字典序。
_DupItem _pickWinner(List<_DupItem> g, S2T s2t) {
  g.sort((a, b) {
    if (a.hasNotes != b.hasNotes) return a.hasNotes ? -1 : 1;
    final at = s2t.hasTraditional(a.rel), bt = s2t.hasTraditional(b.rel);
    if (at != bt) return at ? 1 : -1;
    return a.rel.compareTo(b.rel);
  });
  return g.first;
}

void _cmdDedup(
  String root,
  String outPath,
  String collFilter,
  bool delete,
  bool dryRun,
) {
  final s2t = S2T.fromMapText(File('assets/s2t_map.txt').readAsStringSync());
  final colls = collFilter.isEmpty
      ? null
      : collFilter.split(',').map((s) => s.trim()).toSet();
  final sw = Stopwatch()..start();

  // 1. 全量扫描，建立归一化键。
  final files = <File>[];
  for (final e in Directory(
    root,
  ).listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final name = e.uri.pathSegments.last;
    if (name.startsWith('.') || name.startsWith('author')) continue;
    if (!name.endsWith('.json')) continue;
    files.add(e);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  stderr.writeln(
    'dedup: 发现 ${files.length} 个 JSON 文件（${sw.elapsed.inSeconds}s）',
  );

  final items = <_DupItem>[];
  var parseFailed = 0, arraySkipped = 0, emptyEntries = 0;
  for (var i = 0; i < files.length; i++) {
    if (i % 20000 == 0 && i > 0) {
      stderr.writeln('dedup: 扫描 $i/${files.length}（${sw.elapsed.inSeconds}s）');
    }
    final f = files[i];
    final rel = _rel(root, f.path);
    final collection = rel.split('/').first;
    if (colls != null && !colls.contains(collection)) continue;
    Object? decoded;
    try {
      decoded = json.decode(f.readAsStringSync(encoding: utf8));
    } catch (_) {
      parseFailed++;
      continue;
    }
    if (decoded is List) {
      arraySkipped++;
      continue;
    }
    final parsed = _parsePoem(
      decoded,
      f.uri.pathSegments.last.replaceAll(_jsonExtRe, ''),
    );
    if (parsed == null) {
      emptyEntries++;
      continue;
    }
    final nt = _cleanNorm(s2t, parsed.title);
    final na = _cleanNorm(s2t, parsed.author);
    final nb = _cleanNorm(s2t, parsed.paragraphs.join('\n'));
    final keys = <String?>[
      _m5('$nt\x1f$na\x1f$nb'),
      nb.length >= 2 ? _m5('$na\x1f$nb') : null,
      nb.length >= kDedupMinBody ? _m5(nb) : null,
    ];
    items.add(_DupItem(f.path, rel, collection, parsed.notes.isNotEmpty, keys));
  }
  final total = items.length;
  stderr.writeln(
    'dedup: 解析完成 $total 条（数组跳过 $arraySkipped、'
    '解析失败 $parseFailed、空条目 $emptyEntries）（${sw.elapsed.inSeconds}s）',
  );

  // 2. 三级去重（T1 最严，T3 最松）；上层已判死的条目不再进入下层分组。
  final groups = <_DupGroup>[];
  final doomed = <int>{};
  for (var tier = 0; tier < 3; tier++) {
    final gmap = <String, List<int>>{};
    for (var i = 0; i < items.length; i++) {
      if (doomed.contains(i)) continue;
      final k = items[i].keys[tier];
      if (k == null) continue;
      gmap.putIfAbsent(k, () => <int>[]).add(i);
    }
    final dupKeys = gmap.keys.where((k) => gmap[k]!.length >= 2).toList()
      ..sort(
        (a, b) =>
            items[gmap[a]!.first].rel.compareTo(items[gmap[b]!.first].rel),
      );
    for (final k in dupKeys) {
      final idx = gmap[k]!
        ..sort((a, b) => items[a].rel.compareTo(items[b].rel));
      final winner = _pickWinner(idx.map((i) => items[i]).toList(), s2t);
      final wi = idx.firstWhere((i) => identical(items[i], winner));
      final members = idx.map((i) => items[i]).toList();
      groups.add(_DupGroup(tier, members, winner));
      for (final i in idx) {
        if (i != wi) doomed.add(i);
      }
    }
  }
  final tierCount = List.filled(3, 0);
  final tierDoom = List.filled(3, 0);
  for (final g in groups) {
    tierCount[g.tier]++;
    tierDoom[g.tier] += g.members.length - 1;
  }
  final byColl = <String, int>{};
  for (final i in doomed) {
    byColl[items[i].collection] = (byColl[items[i].collection] ?? 0) + 1;
  }
  stderr.writeln(
    'dedup: 重复组——完全 ${tierCount[0]}（删 ${tierDoom[0]}）、'
    '同文不同题 ${tierCount[1]}（删 ${tierDoom[1]}）、'
    '异名同文 ${tierCount[2]}（删 ${tierDoom[2]}）',
  );

  // 3. 重读涉及查重的文件，供报告展示与被删文件恢复。
  final details = <String, MapEntry<_ParsedPoem, String>>{};
  for (final g in groups) {
    for (final m in g.members) {
      if (details.containsKey(m.rel)) continue;
      try {
        final text = File(m.path).readAsStringSync(encoding: utf8);
        final parsed = _parsePoem(
          json.decode(text),
          m.rel.split('/').last.replaceAll(_jsonExtRe, ''),
        );
        details[m.rel] = MapEntry(
          parsed ?? _ParsedPoem('', '', const [], const []),
          text,
        );
      } catch (_) {
        details[m.rel] = MapEntry(_ParsedPoem('', '', const [], const []), '');
      }
    }
  }

  // 4. 写报告（含被删文件完整 JSON，便于恢复）。
  final sb = StringBuffer();
  sb.writeln('# 语料查重报告');
  sb.writeln(
    '根目录: $root   扫描条目: $total'
    '（数组跳过 $arraySkipped、解析失败 $parseFailed、空条目 $emptyEntries）',
  );
  sb.writeln(
    '匹配规则: 繁→简 + 异体字折叠 + 去内联夹注/标点/空白后比较；'
    'T1 标题+作者+正文全同；T2 作者+正文同；T3 正文同（清洗后字数≥$kDedupMinBody）',
  );
  sb.writeln('保留策略: 有注释 > 简体名文件 > 相对路径字典序');
  sb.writeln();
  sb.writeln('## 汇总');
  sb.writeln('完全重复(T1): ${tierCount[0]} 组，删除 ${tierDoom[0]} 个');
  sb.writeln('同文不同题(T2): ${tierCount[1]} 组，删除 ${tierDoom[1]} 个');
  sb.writeln('异名同文(T3): ${tierCount[2]} 组，删除 ${tierDoom[2]} 个');
  sb.writeln('合计: 删除 ${doomed.length} 个，保留 ${total - doomed.length} 个');
  final collSorted = byColl.keys.toList()..sort();
  sb.writeln('删除分布: ${collSorted.map((c) => '$c×${byColl[c]}').join('，')}');
  sb.writeln();
  sb.writeln('## 分组明细（被删文件附完整 JSON，供恢复）');
  var gi = 0;
  for (final g in groups) {
    gi++;
    final wd = details[g.winner.rel];
    sb.writeln();
    sb.writeln('[T${g.tier + 1}] #$gi ${_tierNames[g.tier]}');
    sb.writeln(
      '  保留  ${g.winner.rel}  ${g.winner.hasNotes ? '有注释' : '无注释'}'
      '  《${wd?.key.title ?? ''}》${wd == null || wd.key.author.isEmpty ? '佚名' : wd.key.author}',
    );
    for (final m in g.members) {
      if (identical(m, g.winner)) continue;
      final d = details[m.rel];
      sb.writeln(
        '  删除  ${m.rel}  ${m.hasNotes ? '有注释' : '无注释'}'
        '  《${d?.key.title ?? ''}》${d == null || d.key.author.isEmpty ? '佚名' : d.key.author}',
      );
      final raw = d == null || d.value.isEmpty
          ? '(读取失败，无原文)'
          : '        ${d.value.replaceAll('\n', '\n        ')}';
      sb.writeln('    JSON:');
      sb.writeln(raw);
    }
  }
  File(outPath).writeAsStringSync(sb.toString(), encoding: utf8);
  stderr.writeln('dedup: 报告已写入 $outPath（${sw.elapsed.inSeconds}s）');

  // 5. 删除（默认不删；--delete 且非 --dry-run 时执行）。
  if (delete && !dryRun) {
    var deleted = 0, failed = 0;
    for (final i in doomed) {
      try {
        File(items[i].path).deleteSync();
        deleted++;
      } catch (_) {
        failed++;
      }
    }
    stderr.writeln(
      'dedup: 已删除 $deleted 个文件（失败 $failed）（${sw.elapsed.inSeconds}s）',
    );
  } else {
    stderr.writeln(
      'dedup: 未加 --delete 或 --dry-run，未删除任何文件'
      '（将删 ${doomed.length} 个）',
    );
  }
  stdout.writeln(
    'dedup 完成: 扫描 $total，重复组 ${groups.length}，'
    '预计删除 ${doomed.length} 个${delete && !dryRun ? '（已删除）' : ''}',
  );
}

// ---- dedup-title（同题清单 → 同题对比） ----

/// 模糊同篇判定：正文为同一版本异文时，长度与相似度需同时达标，
/// 避免把同题不同篇（如李白两首同名《怨情》）误并。
const int kTitleFuzzyMinLen = 20;
const double kTitleFuzzyMinRatio = 0.92;

/// 同题组成员（归一化标题+作者相同的条目）。
class _TItem {
  _TItem(
    this.path,
    this.rel,
    this.collection,
    this.title,
    this.author,
    this.body,
    this.hasNotes,
    this.keys,
  );
  final String path;
  final String rel;
  final String collection;
  final String title;
  final String author;

  /// 归一化正文（异体折叠 + 去夹注/标点/空白后）。
  final String body;
  final bool hasNotes;

  /// [0] md5(body)（同题同文）；[1] md5(title\x1fauthor\x1fbody)（全同）。
  final List<String> keys;
}

class _TCluster {
  _TCluster(this.tier, this.members, this.winner, this.ratio);

  /// 1=同题同文（异体/夹注/标点差异）；2=同题异文（版本一字差）。
  final int tier;
  final List<_TItem> members;
  final _TItem winner;

  /// 异文簇的最小两两相似度（同文簇为 1.0）。
  final double ratio;
}

/// 正文相似度：1 - levenshtein/maxLen。长度差过大直接返回 0。
double _runeSimilarity(String a, String b) {
  final la = a.length, lb = b.length;
  if (la == 0 || lb == 0) return 0;
  if (a == b) return 1;
  final longer = la > lb ? la : lb;
  final diff = (la - lb).abs();
  if (diff > longer * 0.15) return 0;
  var prev = List<int>.filled(lb + 1, 0);
  var curr = List<int>.filled(lb + 1, 0);
  for (var j = 0; j <= lb; j++) {
    prev[j] = j;
  }
  for (var i = 1; i <= la; i++) {
    curr[0] = i;
    final ca = a.codeUnitAt(i - 1);
    for (var j = 1; j <= lb; j++) {
      final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
      curr[j] = math.min(
        prev[j] + 1,
        math.min(curr[j - 1] + 1, prev[j - 1] + cost),
      );
    }
    final t = prev;
    prev = curr;
    curr = t;
  }
  return 1 - prev[lb] / longer;
}

/// 并查集（组内模糊聚类用）。
class _Uf {
  _Uf(int n) : p = List<int>.generate(n, (i) => i);
  final List<int> p;
  int find(int x) {
    while (p[x] != x) {
      p[x] = p[p[x]];
      x = p[x];
    }
    return x;
  }

  void union(int a, int b) => p[find(a)] = find(b);
}

/// 主流版本优先：有注释 > 共识中心性（与其它副本相似度和最高，即最主流文本）
/// > 简体名文件 > 相对路径字典序。
_TItem _pickMainstream(List<_TItem> members) {
  double centroid(_TItem it) {
    var s = 0.0;
    for (final o in members) {
      if (identical(o, it)) continue;
      s += _runeSimilarity(it.body, o.body);
    }
    return s;
  }

  final sorted = [...members]
    ..sort((a, b) {
      if (a.hasNotes != b.hasNotes) return a.hasNotes ? -1 : 1;
      // 正文更接近规范简体文本者更主流（繁体/异体残留少）。
      final at = s2tForWinner.hasTraditional(a.body),
          bt = s2tForWinner.hasTraditional(b.body);
      if (at != bt) return at ? 1 : -1;
      final ca = centroid(a), cb = centroid(b);
      if ((ca - cb).abs() > 1e-6) return ca > cb ? -1 : 1;
      final ant = s2tForWinner.hasTraditional(a.rel),
          bnt = s2tForWinner.hasTraditional(b.rel);
      if (ant != bnt) return ant ? 1 : -1;
      return a.rel.compareTo(b.rel);
    });
  return sorted.first;
}

/// 保留策略共用的繁简判断（映射表只加载一次）。
final S2T s2tForWinner = S2T.fromMapText(
  File('assets/s2t_map.txt').readAsStringSync(),
);

void _cmdDedupTitle(String root, String outPath, bool delete, bool dryRun) {
  final s2t = S2T.fromMapText(File('assets/s2t_map.txt').readAsStringSync());
  final sw = Stopwatch()..start();

  // 1. 全量扫描（跳过数组/隐藏/author 元数据文件）。
  final files = <File>[];
  for (final e in Directory(
    root,
  ).listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final name = e.uri.pathSegments.last;
    if (name.startsWith('.') || name.startsWith('author')) continue;
    if (!name.endsWith('.json')) continue;
    files.add(e);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  stderr.writeln(
    'dedup-title: 发现 ${files.length} 个 JSON 文件（${sw.elapsed.inSeconds}s）',
  );

  // 2. stage1——同题分组（归一化标题+作者），先列出。
  final byTitle = <String, List<_TItem>>{};
  var parseFailed = 0, arraySkipped = 0, emptyEntries = 0;
  for (final f in files) {
    Object? decoded;
    try {
      decoded = json.decode(f.readAsStringSync(encoding: utf8));
    } catch (_) {
      parseFailed++;
      continue;
    }
    if (decoded is List) {
      arraySkipped++;
      continue;
    }
    final parsed = _parsePoem(
      decoded,
      f.uri.pathSegments.last.replaceAll(_jsonExtRe, ''),
    );
    if (parsed == null) {
      emptyEntries++;
      continue;
    }
    final nt = _cleanNorm(s2t, parsed.title);
    final na = _cleanNorm(s2t, parsed.author);
    if (nt.isEmpty) continue;
    final body = _cleanNorm(s2t, parsed.paragraphs.join('\n'));
    final item = _TItem(
      f.path,
      _rel(root, f.path),
      _rel(root, f.path).split('/').first,
      parsed.title,
      parsed.author,
      body,
      parsed.notes.isNotEmpty,
      <String>[_m5(body), _m5('$nt\x1f$na\x1f$body')],
    );
    // 分组键只认归一化标题+作者（文件名不带入，否则清明日对酒.json 与
    // 清明日对酒-高翥.json 这类同题件会被拆开）。
    final display = na.isEmpty ? '《$nt》佚名' : '《$nt》$na';
    byTitle.putIfAbsent(display, () => <_TItem>[]).add(item);
  }
  final multiGroups = byTitle.entries.where((e) => e.value.length >= 2).toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final sameTitleTotal = multiGroups.fold<int>(0, (s, e) => s + e.value.length);
  stderr.writeln(
    'dedup-title: 同题（标题+作者归一化相同）且 ≥2 条的组: '
    '${multiGroups.length} 组、合计 $sameTitleTotal 条（${sw.elapsed.inSeconds}s）',
  );

  // 3. stage2——组内对比：精确同文成簇，剩余正文两两模糊聚类。
  final clusters = <_TCluster>[];
  final independentGroups = <String>[]; // 同名不同文（非重复，列清单用）
  for (final g in multiGroups) {
    final members = g.value;
    final exact = <String, List<_TItem>>{};
    for (final m in members) {
      exact.putIfAbsent(m.keys[0], () => <_TItem>[]).add(m);
    }
    final reps = <_TItem>[];
    for (final bucket in exact.values) {
      if (bucket.length >= 2) {
        clusters.add(_TCluster(1, bucket, _pickMainstream(bucket), 1));
        reps.add(bucket.first);
      } else {
        reps.add(bucket.first);
      }
    }
    if (reps.length < 2) continue;
    if (reps.length > 200) {
      independentGroups.add('${g.key}  （组内正文版本过多，仅精确对比，未模糊合并）');
      continue;
    }
    // 代表正文两两模糊聚类（长度达标才比）。
    final eligible = <_TItem>[];
    for (final r in reps) {
      if (r.body.length >= kTitleFuzzyMinLen) eligible.add(r);
    }
    final uf = _Uf(reps.length);
    var merged = false;
    for (var i = 0; i < eligible.length; i++) {
      for (var j = i + 1; j < eligible.length; j++) {
        final ai = reps.indexOf(eligible[i]);
        final bi = reps.indexOf(eligible[j]);
        if (ai < 0 || bi < 0) continue;
        final ratio = _runeSimilarity(eligible[i].body, eligible[j].body);
        if (ratio >= kTitleFuzzyMinRatio) {
          uf.union(ai, bi);
          merged = true;
        }
      }
    }
    if (!merged) {
      independentGroups.add('${g.key}（同名不同文 ${reps.length} 篇，均保留）');
      continue;
    }
    // 收集每个连通分量（≥2 成员才是簇）。
    final byRoot = <int, List<_TItem>>{};
    for (var i = 0; i < reps.length; i++) {
      byRoot.putIfAbsent(uf.find(i), () => <_TItem>[]).add(reps[i]);
    }
    for (final comp in byRoot.values) {
      if (comp.length < 2) continue;
      // 展开：同文桶内所有成员都参与（winner 之后统一删）。
      final expanded = <_TItem>[];
      for (final r in comp) {
        expanded.addAll(exact[r.keys[0]]!);
      }
      // 簇相似度取该簇成员两两的最小值。
      var minRatio = 1.0;
      for (var a = 0; a < expanded.length; a++) {
        for (var b = a + 1; b < expanded.length; b++) {
          final r = _runeSimilarity(expanded[a].body, expanded[b].body);
          if (r < minRatio) minRatio = r;
        }
      }
      clusters.add(_TCluster(2, expanded, _pickMainstream(expanded), minRatio));
    }
  }

  final doomed = <_TItem>{};
  for (final c in clusters) {
    doomed.addAll(c.members.where((m) => !identical(m, c.winner)));
  }
  final byColl = <String, int>{};
  for (final m in doomed) {
    byColl[m.collection] = (byColl[m.collection] ?? 0) + 1;
  }
  stderr.writeln(
    'dedup-title: 重复组——同题同文 ${clusters.where((c) => c.tier == 1).length}、'
    '同题异文 ${clusters.where((c) => c.tier == 2).length}，预计删除 ${doomed.length} 个',
  );

  // 4. 写报告：先同题清单，再分组明细（被删文件附完整 JSON）。
  final sb = StringBuffer();
  sb.writeln('# 同题查重报告（dedup-title）');
  sb.writeln(
    '根目录: $root   同题组: ${multiGroups.length}（合计 $sameTitleTotal 条），'
    '解析失败 $parseFailed、数组跳过 $arraySkipped、空条目 $emptyEntries',
  );
  sb.writeln(
    '规则: 先按归一化（繁→简+异体折叠）标题+作者列出同题组，再组内比正文：'
    '同文（异体/夹注/标点差异）或高度相似（Levenshtein 相似度≥'
    '${(kTitleFuzzyMinRatio * 100).toStringAsFixed(0)}%、正文≥$kTitleFuzzyMinLen 字）'
    '视为同篇异版；同名不同文（如李白两首《怨情》）不合并。',
  );
  sb.writeln('保留策略: 有注释 > 最主流文本（与其它副本相似度和最高）> 简体名 > 路径字典序');
  sb.writeln();
  sb.writeln('## 同题清单（stage1：同题≥2条的组，进入 stage2 正文对比）');
  for (final g in multiGroups) {
    final distinct = g.value.map((m) => m.keys[0]).toSet().length;
    final inClusters = clusters
        .where((c) => c.members.any((m) => g.value.contains(m)))
        .length;
    final action = inClusters > 0
        ? '合并 $inClusters 簇'
        : (distinct == 1 ? '完全同文（应已在此前 dedup 处理，复查）' : '同名不同文，保留');
    sb.writeln('  ${g.key}  ×${g.value.length}（正文版本 $distinct）→ $action');
  }
  if (independentGroups.isNotEmpty) {
    sb.writeln();
    sb.writeln('## 同名不同文（保留，不删）');
    for (final s in independentGroups) {
      sb.writeln('  $s');
    }
  }
  sb.writeln();
  sb.writeln('## 汇总');
  sb.writeln('同题同文(T1\') : ${clusters.where((c) => c.tier == 1).length} 组');
  sb.writeln('同题异文(T2\') : ${clusters.where((c) => c.tier == 2).length} 组');
  sb.writeln(
    '合计: 删除 ${doomed.length} 个，同题组内保留 '
    '${sameTitleTotal - doomed.length} 个',
  );
  final collSorted = byColl.keys.toList()..sort();
  sb.writeln('删除分布: ${collSorted.map((c) => '$c×${byColl[c]}').join('，')}');
  sb.writeln();
  sb.writeln('## 分组明细（被删文件附完整 JSON，供恢复）');
  var gi = 0;
  for (final c in clusters) {
    gi++;
    sb.writeln();
    sb.writeln(
      '[T${c.tier}\'] #$gi ${c.tier == 1 ? '同题同文' : '同题异文（相似度 ${(c.ratio * 100).toStringAsFixed(1)}%）'}'
      ' 《${c.winner.title}》${c.winner.author.isEmpty ? '佚名' : c.winner.author}',
    );
    sb.writeln(
      '  保留  ${c.winner.rel}  ${c.winner.hasNotes ? '有注释' : '无注释'}'
      '（主流版本）',
    );
    for (final m in c.members) {
      if (identical(m, c.winner)) continue;
      sb.writeln('  删除  ${m.rel}  ${m.hasNotes ? '有注释' : '无注释'}');
      final text = File(m.path).existsSync()
          ? File(m.path).readAsStringSync(encoding: utf8)
          : '(读取失败)';
      sb.writeln('    JSON:');
      sb.writeln('        ${text.replaceAll('\n', '\n        ')}');
    }
  }
  File(outPath).writeAsStringSync(sb.toString(), encoding: utf8);
  stderr.writeln('dedup-title: 报告已写入 $outPath（${sw.elapsed.inSeconds}s）');

  // 5. 删除（默认不删）。
  if (delete && !dryRun) {
    var deleted = 0, failed = 0;
    for (final m in doomed) {
      try {
        File(m.path).deleteSync();
        deleted++;
      } catch (_) {
        failed++;
      }
    }
    stderr.writeln(
      'dedup-title: 已删除 $deleted 个文件（失败 $failed）'
      '（${sw.elapsed.inSeconds}s）',
    );
  } else {
    stderr.writeln(
      'dedup-title: 未加 --delete 或 --dry-run，未删除任何文件'
      '（将删 ${doomed.length} 个）',
    );
  }
  stdout.writeln(
    'dedup-title 完成: 同题组 ${multiGroups.length}，重复簇 ${clusters.length}，'
    '预计删除 ${doomed.length} 个${delete && !dryRun ? '（已删除）' : ''}',
  );
}

// ---- subtitle（同名副标题补写 + 蒙学格式修复） ----

/// 精选副标题表：[归一化作者键, 归一化首句前缀键, 完整新标题]。
/// 用于跨作者重名但需要专名副题的知名作品（词牌 + 首句副题）。
const List<(String, String, String)> kSubtitleOverrides = [
  ('辛弃疾', '东风夜放花千树', '青玉案·元夕'),
  ('贺铸', '少年侠气', '六州歌头·少年侠气'),
  ('苏轼', '缺月挂疏桐', '卜算子·黄州定慧院寓居作'),
  ('辛弃疾', '甚矣吾衰矣', '贺新郎·甚矣吾衰矣'),
  ('唐婉', '世情薄', '钗头凤·世情薄'),
  ('陆游', '红酥手', '钗头凤·红酥手'),
  ('李清照', '绣面芙蓉一笑开', '浣溪沙·闺情'),
  ('李白', '大鹏飞兮振八裔', '临终歌'),
];

/// 蒙学目录作者「（宋）×××」式朝代括号前缀（与去重键不一致的根源之一，
/// 只在 蒙学 目录剥离，避免误伤「范静妻沈氏（沈满愿）」这类本体信息）。
final RegExp _mxAuthorPrefixRe = RegExp(r'^（[^（）]{1,3}）');

/// 自动副题截断点：首个标点/引号处截断。
final RegExp _subCutRe = RegExp(
  r"""[，。、；：！？,.:;!?…—·・•~～《》〈〉「」『』（）()"‘’“”\s]""",
);

/// 条目容器：data 为解码后的 JSON Map（就地改写），parsed 随改写刷新。
class _SubEntry {
  _SubEntry(this.path, this.rel, this.collection, this.data);
  final String path;
  final String rel;
  final String collection; // 根目录直下文件为 _root
  final Map data;
  bool dirty = false;
  _ParsedPoem? parsed;

  /// 文件名回退题名（与打包器一致）。
  String get fallbackTitle => rel.split('/').last.replaceAll(_jsonExtRe, '');

  void reparse() => parsed = _parsePoem(data, fallbackTitle);
}

/// 从首个非空段落提取自动副题。默认取首个标点前、至多 7 字；
/// 撞名时可取整段并扩展到 14/20 字，保留更多正文特征。
String _autoSubtitle(
  List<String> paras, {
  int maxLength = 7,
  bool wholeParagraph = false,
}) {
  for (final raw in paras) {
    var s = raw.trim();
    if (s.isEmpty) continue;
    s = s.replaceAll(RegExp(r"""^[\s「」『』《》〈〉"‘’“”]+"""), '');
    if (wholeParagraph) {
      s = s.replaceAll(_subCutRe, '');
    } else {
      final m = _subCutRe.firstMatch(s);
      if (m != null) s = s.substring(0, m.start);
    }
    s = s.trim();
    if (s.isEmpty) continue;
    final runes = s.runes.toList();
    if (runes.length > maxLength) {
      s = String.fromCharCodes(runes.take(maxLength));
    }
    return s;
  }
  return '';
}

/// 是否已是本工具生成的首句/扩展首句/撞名编号后缀。
/// 同时用于幂等判断和排除词牌表证据，防止自动题名在下一轮形成新分组。
bool _hasAutoSubtitle(String title, List<String> paras) {
  final sub = _autoSubtitle(paras);
  if (sub.isEmpty) return false;
  final candidates = <String>[
    sub,
    _autoSubtitle(paras, maxLength: 14, wholeParagraph: true),
    _autoSubtitle(paras, maxLength: 20, wholeParagraph: true),
  ];
  if (candidates.any((s) => s.isNotEmpty && title.endsWith('·$s'))) {
    return true;
  }
  return RegExp('·${RegExp.escape(sub)}（[一二三四五六七八九十]+）\$').hasMatch(title);
}

void _cmdSubtitle(String root, String outPath, bool noAuto, bool dryRun) {
  final s2t = S2T.fromMapText(File('assets/s2t_map.txt').readAsStringSync());
  final sw = Stopwatch()..start();

  // 1. 全量载入（数组文件与解析失败文件不动，仅计数）。
  final entries = <_SubEntry>[];
  var parseFailed = 0, arraySkipped = 0;
  for (final f in _scanJson(root)) {
    Object? decoded;
    try {
      decoded = json.decode(f.readAsStringSync(encoding: utf8));
    } catch (_) {
      parseFailed++;
      continue;
    }
    if (decoded is! Map) {
      arraySkipped++;
      continue;
    }
    final rel = _rel(root, f.path);
    final e = _SubEntry(
      f.path,
      rel,
      rel.contains('/') ? rel.split('/').first : '_root',
      decoded,
    );
    e.reparse();
    entries.add(e);
  }
  stderr.writeln(
    'subtitle: 载入 ${entries.length} 个条目'
    '（数组跳过 $arraySkipped、解析失败 $parseFailed，${sw.elapsed.inMilliseconds}ms）',
  );

  final sb = StringBuffer();
  sb.writeln('# 同名副标题补写报告（subtitle）');
  sb.writeln(
    '根目录: $root   条目: ${entries.length}'
    '（数组跳过 $arraySkipped、解析失败 $parseFailed）'
    '${noAuto ? '（--no-auto：仅精选表与蒙学修复）' : ''}',
  );
  sb.writeln();

  var writes = 0;
  final changedRels = <String>[];

  /// 就地写 title 并标记 dirty（dry-run 只标记不写值，报告仍列出）。
  void apply(_SubEntry e, String newTitle, String why) {
    if (e.parsed?.title == newTitle) return; // 幂等：已是目标题名
    if (!dryRun) e.data['title'] = newTitle;
    e.dirty = true;
    writes++;
    changedRels.add(e.rel);
    sb.writeln('  [$why] ${e.rel}');
    sb.writeln('      ${e.parsed?.title ?? '(空)'} → $newTitle');
    if (!dryRun) e.reparse();
  }

  // 2. 蒙学 pass-A：作者剥「（朝代）」前缀。
  sb.writeln('## 蒙学修复');
  var mxAuthorFixed = 0, mxTitleFixed = 0;
  for (final e in entries) {
    if (e.collection != '蒙学') continue;
    final author = e.data['author'];
    if (author is String) {
      final m = _mxAuthorPrefixRe.firstMatch(author);
      if (m != null) {
        if (!dryRun) e.data['author'] = author.substring(m.end);
        e.dirty = true;
        mxAuthorFixed++;
        sb.writeln('  [作者去前缀] ${e.rel}: $author → ${author.substring(m.end)}');
        if (!dryRun) e.reparse();
      }
    }
    // pass-B：无 title 且有 chapter+subchapter → title = 'chapter subchapter'。
    final hasTitle =
        e.data['title'] is String &&
        (e.data['title'] as String).trim().isNotEmpty;
    final chapter = e.data['chapter'];
    final sub = e.data['subchapter'];
    if (!hasTitle &&
        chapter is String &&
        chapter.trim().isNotEmpty &&
        sub is String &&
        sub.trim().isNotEmpty) {
      apply(e, '${chapter.trim()} ${sub.trim()}', '蒙学补题');
      mxTitleFixed++;
    }
  }
  sb.writeln('  pass-A 作者去前缀 $mxAuthorFixed 条；pass-B 补题 $mxTitleFixed 条');
  sb.writeln();

  // 3. 精选表：作者（互为后缀）+ 首句前缀定位，命中唯一才改。
  sb.writeln('## 精选副标题表');
  var curatedApplied = 0, curatedConflict = 0, curatedMissing = 0;
  for (final (nAuthor, nFirst, newTitle) in kSubtitleOverrides) {
    final hits = <_SubEntry>[];
    for (final e in entries) {
      final p = e.parsed;
      if (p == null || p.paragraphs.isEmpty) continue;
      final na = _cleanNorm(s2t, p.author);
      if (na.isEmpty) continue;
      if (!(na == nAuthor || na.endsWith(nAuthor) || nAuthor.endsWith(na))) {
        continue;
      }
      if (!_cleanNorm(s2t, p.paragraphs.first).startsWith(nFirst)) continue;
      hits.add(e);
    }
    if (hits.isEmpty) {
      curatedMissing++;
      sb.writeln('  [未找到] 作者≈$nAuthor 且首句≈$nFirst → $newTitle');
      continue;
    }
    if (hits.length > 1) {
      curatedConflict++;
      sb.writeln(
        '  [冲突] 作者≈$nAuthor 且首句≈$nFirst 命中 ${hits.length} 个'
        '（${hits.map((h) => h.rel).join('、')}），不自动改',
      );
      continue;
    }
    final e = hits.single;
    if (e.parsed?.title == newTitle) {
      sb.writeln('  [幂等] ${e.rel} 已为「$newTitle」');
      continue;
    }
    apply(e, newTitle, '精选');
    curatedApplied++;
  }
  sb.writeln('  精选改写 $curatedApplied；冲突 $curatedConflict；未找到 $curatedMissing');
  sb.writeln();

  // 4. 自动规则：同作者 + 同基题（跨集合）有多首正文时，给裸词牌名及
  // 组内完全同题的作品追加「·首句副题」。基题取首个 ·/括号之前，
  // 因而「念奴娇」会与「念奴娇·梅」「念奴娇（赠妓…）」同组；已有专名
  // 副题且题名唯一的作品保持原样。
  var autoGroups = 0, autoApplied = 0, autoSubEmpty = 0;
  if (!noAuto) {
    sb.writeln('## 自动副题（同作者同基题，跨集合）');
    // 词牌表只从明确词集合及近现代作品提取，避免把元曲剧本的
    // 「前腔」「一枝花」等场次/角色标题误当词牌批量改名。
    final ciHeads = <String>{};
    for (final e in entries) {
      if (!const {'宋词', '五代诗词', '近现代诗'}.contains(e.collection)) {
        continue;
      }
      final p = e.parsed;
      if (p == null || !p.title.contains(RegExp(r'[·・]'))) continue;
      if (_hasAutoSubtitle(p.title, p.paragraphs)) continue;
      final head = p.title.split(RegExp(r'[·・]')).first;
      final nh = _cleanNorm(s2t, head);
      if (nh.isNotEmpty) ciHeads.add(nh);
    }
    final groups = <String, List<_SubEntry>>{};
    for (final e in entries) {
      final p = e.parsed;
      if (p == null || p.paragraphs.isEmpty) continue;
      final na = _cleanNorm(s2t, p.author);
      if (na.isEmpty) continue;
      final cut = RegExp(r'[·・（(]').firstMatch(p.title);
      final head = (cut == null ? p.title : p.title.substring(0, cut.start))
          .trim();
      final nh = _cleanNorm(s2t, head);
      final nt = _cleanNorm(s2t, p.title);
      if (nh.isEmpty || nt.isEmpty) continue;
      // 词牌按基题分组；其余体裁仅在完整题名完全相同时分组。
      final key = ciHeads.contains(nh)
          ? 'ci\x1f$na\x1f$nh'
          : 'exact\x1f$na\x1f$nt';
      groups.putIfAbsent(key, () => <_SubEntry>[]).add(e);
    }
    for (final g in groups.entries) {
      if (g.value.length < 2) continue;
      final bodies = g.value
          .map((e) => _cleanNorm(s2t, e.parsed!.paragraphs.join('\n')))
          .where((s) => s.isNotEmpty)
          .toSet();
      if (bodies.length < 2) continue; // 同文异版交给 dedup，不拿副题掩盖重复。
      autoGroups++;
      final titleCounts = <String, int>{};
      final usedTitles = <String>{};
      for (final e in g.value) {
        final nt = _cleanNorm(s2t, e.parsed!.title);
        titleCounts[nt] = (titleCounts[nt] ?? 0) + 1;
        usedTitles.add(nt);
      }
      for (final e in g.value) {
        final p = e.parsed!;
        final nt = _cleanNorm(s2t, p.title);
        final isBare = !RegExp(r'[·・（(]').hasMatch(p.title);
        if (!isBare && (titleCounts[nt] ?? 0) < 2) continue;
        final sub = _autoSubtitle(p.paragraphs);
        if (sub.isEmpty) {
          autoSubEmpty++;
          sb.writeln('  [无副题] ${e.rel}（首段全为标点）');
          continue;
        }
        if (_hasAutoSubtitle(p.title, p.paragraphs)) continue; // 幂等
        final candidates = <String>[sub];
        // 长题已有足够辨识信息，撞名时直接编号，避免再拼 20 字正文。
        if (p.title.runes.length <= 40) {
          candidates.addAll([
            _autoSubtitle(p.paragraphs, maxLength: 14, wholeParagraph: true),
            _autoSubtitle(p.paragraphs, maxLength: 20, wholeParagraph: true),
          ]);
        }
        final uniqueCandidates = candidates
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList();
        String? newTitle;
        String? newNorm;
        for (final candidate in uniqueCandidates) {
          final title = '${p.title}·$candidate';
          final normalized = _cleanNorm(s2t, title);
          if (usedTitles.contains(normalized)) continue;
          newTitle = title;
          newNorm = normalized;
          break;
        }
        // 极短首句（如「何处」）扩展后仍可能撞名；按稳定路径顺序编号，
        // 保证同组每首都可区分，且重复执行不会产生新题名。
        if (newTitle == null) {
          var index = 2;
          while (true) {
            final title = '${p.title}·$sub（${_cnIndex(index)}）';
            final normalized = _cleanNorm(s2t, title);
            if (!usedTitles.contains(normalized)) {
              newTitle = title;
              newNorm = normalized;
              sb.writeln('  [撞名编号] ${e.rel} → $title');
              break;
            }
            index++;
          }
        }
        apply(e, newTitle, isBare ? '裸题' : '同题');
        usedTitles.add(newNorm!);
        autoApplied++;
      }
    }
    sb.writeln('  自动组 $autoGroups 组、改写 $autoApplied 条、副题缺失 $autoSubEmpty 条');
    sb.writeln();
  }

  // 5. 写盘（仅 dirty 条目；保持 2 空格缩进与无尾随换行）。
  if (!dryRun) {
    var failed = 0;
    for (final e in entries) {
      if (!e.dirty) continue;
      try {
        _writeJson(e.path, e.data);
      } catch (_) {
        failed++;
      }
    }
    stderr.writeln(
      'subtitle: 写盘 ${writes - failed} 个（失败 $failed）'
      '（${sw.elapsed.inSeconds}s）',
    );
  } else {
    stderr.writeln(
      'subtitle: dry-run，未写盘（将改 $writes 个）'
      '（${sw.elapsed.inSeconds}s）',
    );
  }

  // 6. 报告收尾。
  sb.writeln();
  sb.writeln('## 汇总');
  sb.writeln(
    '蒙学：作者去前缀 $mxAuthorFixed、补题 $mxTitleFixed；'
    '精选改写 $curatedApplied（冲突 $curatedConflict、未找到 $curatedMissing）；'
    '自动改写 $autoApplied（组 $autoGroups）；'
    '合计将改 ${changedRels.length} 个文件${dryRun ? '（dry-run）' : ''}',
  );
  File(outPath).writeAsStringSync(sb.toString(), encoding: utf8);
  stderr.writeln('subtitle: 报告已写入 $outPath');
  stdout.writeln(
    'subtitle 完成: 蒙学 ${mxAuthorFixed + mxTitleFixed}、'
    '精选 $curatedApplied、自动 $autoApplied，'
    '合计 ${changedRels.length} 个${dryRun ? '（dry-run，未落盘）' : '（已落盘）'}',
  );
}
