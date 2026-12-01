/// 语料维护 CLI：多首拆分 / 朝代归类 / 繁体转简体 / 注释补写 / 缺失清单 /
/// 全库查重去重（繁简、跨集合、同文不同题、异名同文）。
///
/// 用法：
/// ```
/// dart run tool/corpus_tool.dart split     [--root chinese-poetry] [--dry-run]
/// dart run tool/corpus_tool.dart classify  [--root chinese-poetry] [--dry-run]
/// dart run tool/corpus_tool.dart tosimp    [--root chinese-poetry] [--dry-run]
/// dart run tool/corpus_tool.dart apply-notes --from notes.jsonl [--dry-run]
/// dart run tool/corpus_tool.dart list-missing [--root chinese-poetry]
/// dart run tool/corpus_tool.dart dedup    [--root chinese-poetry] [--out report.txt] [--coll 全唐诗,...] [--delete] [--dry-run]
/// ```
library;

import 'dart:convert';
import 'dart:io';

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
  // 辽 / 金（本库无独立集合，入元明清诗）
  '萧观音': '元明清', '寺公大师': '元明清',
  '丘处机': '元明清', '吴激': '元明清', '蔡松年': '元明清',
  '段克己': '元明清', '段成己': '元明清', '元好问': '元明清',
  // 元
  '张养浩': '元', '萨都剌': '元', '白朴': '元', '管道升': '元',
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
  '中吕·', '仙吕·', '南吕·', '正宫·', '越调·', '双调·', '商调·',
  '黄钟·', '般涉·', '大石·', '歇指·', '高平·', '角调·', '道宫·', '宫调·',
];

/// 元曲集合显式收录（非宫调前缀但确定是散曲/杂剧）。
/// 注意：风入松、满江红等词牌与曲牌重名，词牌作品（如虞集《风入松》、
/// 萨都剌《满江红》）按「词」归 元明清诗，不在此列。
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
  '五代诗词', '宋诗', '元明清诗', '汉魏六朝诗', '曹操诗集', '水墨唐诗',
  '纳兰性德', '近现代诗', '古诗十九首', '古逸歌谣',
];

final RegExp _labelRe = RegExp(r'^([^：:]{1,20})[：:]\s*(.+)$', dotAll: true);
final RegExp _numLabelRe = RegExp(r'^其[一二三四五六七八九十]+$');
final RegExp _groupNumRe = RegExp(r'^(.+·)其[一二三四五六七八九十]+$');
final RegExp _countSuffixRe = RegExp(r'（[^）]*(?:首|选|全帙|俱全)[^）]*）$');

/// 标题里的「（N首）/（…N曲）」计数后缀（无段标签的组诗用）。
final RegExp _countNRe = RegExp(
    r'（[^）]*?([0-9]{1,3}|[一二三四五六七八九十]{1,3})\s*(首|曲)[^）]*）$');
final RegExp _inlineZhiRe = RegExp(r'（之[一二三四五六七八九十]+）');

/// 中文数字 → int（≤99）。
int _cnNum(String s) {
  const d = {'零': 0, '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5,
    '六': 6, '七': 7, '八': 8, '九': 9, '十': 10};
  if (int.tryParse(s) != null) return int.parse(s);
  if (s.length == 1) return d[s] ?? -1;
  if (s.startsWith('十')) return 10 + (d[s[1]] ?? 0);
  if (s.endsWith('十')) return (d[s[0]] ?? 0) * 10;
  if (s.length == 2) return (d[s[0]] ?? 0) * 10 + (d[s[1]] ?? 0);
  return -1;
}

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('用法: dart run tool/corpus_tool.dart '
        '<split|classify|tosimp|apply-notes|list-missing|dedup> '
        '[--root chinese-poetry] [--dry-run]');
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
      _cmdDedup(root, flags['out'] ?? 'dedup_report.txt',
          flags['coll'] ?? '', flags.containsKey('delete'), dryRun);
    default:
      stderr.writeln('未知命令: $cmd');
      exit(1);
  }
}

// ---- 公共工具 ----

List<File> _scanJson(String root) {
  final files = <File>[];
  for (final e in Directory(root).listSync(recursive: true, followLinks: false)) {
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
      encoding: utf8);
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
          stdout.writeln('拆分（计数） ${_rel(root, f.path)}: $title → $wrote 首'
              '${dryRun ? '（dry-run）' : ''}');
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
      stdout.writeln('拆分 ${_rel(root, f.path)}: $title → $wrote 首'
          '${dryRun ? '（dry-run）' : ''}');
    }
  }
  stdout.writeln('split 完成: $files 个文件拆出 $parts 首${dryRun ? '（dry-run，未落盘）' : ''}');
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
      final key = _dupKey(s2t, o['title'] as String? ?? '',
          o['author'] as String? ?? '');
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
  for (final f in Directory(netDir)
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
      final exData = json.decode(File(existing).readAsStringSync(encoding: utf8));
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
    if (!targetDir.existsSync() && !dryRun) targetDir.createSync(recursive: true);
    final dst = '${targetDir.path}/${f.uri.pathSegments.last}';
    if (File(dst).existsSync()) {
      stderr.writeln('目标同名文件已存在，跳过: $rel');
      continue;
    }
    if (!dryRun) {
      final r = Process.runSync('git', ['mv', rel, _rel(root, dst)],
          workingDirectory: root);
      if (r.exitCode != 0) f.renameSync(dst); // 未跟踪文件回退普通移动
    }
    moved[collection] = (moved[collection] ?? 0) + 1;
    stdout.writeln('迁移 $rel → $collection${dryRun ? '（dry-run）' : ''}');
  }
  stdout.writeln('classify 完成: 迁入 ${moved.entries.map((e) => '${e.key}×${e.value}').join(', ')}'
      '；合并 $dupMerged；去重删 $dupDropped；留网络拾遗 $kept');
  if (unmapped.isNotEmpty) {
    stdout.writeln('未映射作者（留在网络拾遗，共 ${unmapped.length} 人）: '
        '${unmapped.toList()..sort()}');
  }
}

String _dupKey(S2T s2t, String title, String author) =>
    '${s2t.normalize(title)}\x1f${s2t.normalize(author)}';

/// 佚名篇回退归类：敦煌曲子→全唐诗；先秦歌谣→古逸歌谣；明俗曲→元明清诗；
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
  if (title.contains('水浒') || name.contains('水浒')) return '元明清诗';
  for (final k in const ['赤日炎炎似火烧', '浔阳楼反诗', '藏头诗·芦花丛里一扁舟',
      '打鱼一世蓼儿洼', '石碣村歌']) {
    if (title.contains(k)) return '元明清诗';
  }
  for (final k in const ['唐天宝中童谣', '唐武后时童谣']) {
    if (title.contains(k)) return '全唐诗';
  }
  // 明代俗曲（冯梦龙《山歌》/《挂枝儿》等）。
  for (final k in const ['挂枝儿', '劈破玉歌', '锁南枝', '驻云飞', '罗江怨', '山歌']) {
    if (title.startsWith(k) || title.contains('·') && title.split('·').first == k) {
      return '元明清诗';
    }
  }
  // 先秦歌谣（周/春秋战国/楚/秦/晋国早年）。
  for (final k in const ['周初童谣', '周末时童谣', '楚昭王时童谣', '鲁国童谣',
      '晋献公时童谣', '晋惠公时童谣', '秦始皇歌']) {
    if (title.startsWith(k)) return '古逸歌谣';
  }
  // 敦煌曲子/佛教联章（十二时、五更转、百岁篇、云谣集杂曲子）。
  for (final k in const ['十二时', '五更转', '百岁篇']) {
    if (title.startsWith(k)) return '全唐诗';
  }
  // 敦煌歌辞的词牌作品（本库佚名词牌作品皆敦煌曲子词）。
  final head = title.split(RegExp(r'[·（]')).first;
  const dunhuangCiPai = ['倾杯乐', '凤归云', '内家娇', '拜新月', '抛球乐',
    '洞仙歌', '柳青娘', '喜秋天', '望江南', '破阵子', '定风波', '菩萨蛮',
    '浣溪沙', '生查子', '渔歌子', '竹枝子', '鹊踏枝', '天仙子'];
  if (dunhuangCiPai.contains(head)) return '全唐诗';
  final dunhuang = notesText.contains('敦煌') || notesText.contains('云谣') ||
      notesText.contains('吐鲁番') || notesText.contains('伯希和') ||
      notesText.contains('斯四六〇');
  if (dunhuang) return '全唐诗';
  // 其余（南朝乐府、北朝民歌、历代童谣、汉魏乐府）→ 汉魏六朝诗。
  return '汉魏六朝诗';
}

/// 朝代 → 集合（词按词牌入宋词/五代诗词，散曲入元曲）。
String _routeCollection(String dynasty, String title, String author,
    Set<String> ciPai, Set<String> quPai) {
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
      final isCi = title.contains('·') &&
          (ciPai.contains(head) || kCiExtra.contains(head));
      return isCi ? '宋词' : '宋诗';
    case '元明清':
      return '元明清诗';
    case '元':
      if (kQuTones.any((t) => title.startsWith(t))) return '元曲';
      return '元明清诗';
    case '明':
    case '清':
      return '元明清诗';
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
  stdout.writeln('tosimp 完成: 扫描 $total 个文件，繁→简改写内容 $changed 个、'
      '改名 $renamed 个${dryRun ? '（dry-run，未落盘）' : ''}');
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
  stdout.writeln('apply-notes 完成: 写入 $wrote 篇，跳过 $skipped 篇'
      '${dryRun ? '（dry-run，未落盘）' : ''}');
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

/// 清洗归一化：繁→简 + ASCII 小写化后，仅保留汉字/字母/数字（去标点与空白）。
String _cleanNorm(S2T s2t, String s) {
  final norm = s2t.normalize(s);
  final sb = StringBuffer();
  for (final r in norm.runes) {
    if (_isCjkAlnum(r)) sb.writeCharCode(r);
  }
  return sb.toString();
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
  final title = str(o['title']) ??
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
        rawNotes.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty));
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

void _cmdDedup(String root, String outPath, String collFilter, bool delete,
    bool dryRun) {
  final s2t = S2T.fromMapText(File('assets/s2t_map.txt').readAsStringSync());
  final colls = collFilter.isEmpty
      ? null
      : collFilter.split(',').map((s) => s.trim()).toSet();
  final sw = Stopwatch()..start();

  // 1. 全量扫描，建立归一化键。
  final files = <File>[];
  for (final e in Directory(root).listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final name = e.uri.pathSegments.last;
    if (name.startsWith('.') || name.startsWith('author')) continue;
    if (!name.endsWith('.json')) continue;
    files.add(e);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  stderr.writeln('dedup: 发现 ${files.length} 个 JSON 文件（${sw.elapsed.inSeconds}s）');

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
        decoded, f.uri.pathSegments.last.replaceAll(_jsonExtRe, ''));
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
    items.add(_DupItem(
        f.path, rel, collection, parsed.notes.isNotEmpty, keys));
  }
  final total = items.length;
  stderr.writeln('dedup: 解析完成 $total 条（数组跳过 $arraySkipped、'
      '解析失败 $parseFailed、空条目 $emptyEntries）（${sw.elapsed.inSeconds}s）');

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
      ..sort((a, b) =>
          items[gmap[a]!.first].rel.compareTo(items[gmap[b]!.first].rel));
    for (final k in dupKeys) {
      final idx = gmap[k]!..sort((a, b) => items[a].rel.compareTo(items[b].rel));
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
  stderr.writeln('dedup: 重复组——完全 ${tierCount[0]}（删 ${tierDoom[0]}）、'
      '同文不同题 ${tierCount[1]}（删 ${tierDoom[1]}）、'
      '异名同文 ${tierCount[2]}（删 ${tierDoom[2]}）');

  // 3. 重读涉及查重的文件，供报告展示与被删文件恢复。
  final details = <String, MapEntry<_ParsedPoem, String>>{};
  for (final g in groups) {
    for (final m in g.members) {
      if (details.containsKey(m.rel)) continue;
      try {
        final text = File(m.path).readAsStringSync(encoding: utf8);
        final parsed = _parsePoem(json.decode(text),
            m.rel.split('/').last.replaceAll(_jsonExtRe, ''));
        details[m.rel] = MapEntry(
            parsed ?? _ParsedPoem('', '', const [], const []), text);
      } catch (_) {
        details[m.rel] = MapEntry(_ParsedPoem('', '', const [], const []), '');
      }
    }
  }

  // 4. 写报告（含被删文件完整 JSON，便于恢复）。
  final sb = StringBuffer();
  sb.writeln('# 语料查重报告');
  sb.writeln('根目录: $root   扫描条目: $total'
      '（数组跳过 $arraySkipped、解析失败 $parseFailed、空条目 $emptyEntries）');
  sb.writeln('匹配规则: 繁→简 + 去标点/空白后比较；'
      'T1 标题+作者+正文全同；T2 作者+正文同；T3 正文同（清洗后字数≥$kDedupMinBody）');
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
    sb.writeln('  保留  ${g.winner.rel}  ${g.winner.hasNotes ? '有注释' : '无注释'}'
        '  《${wd?.key.title ?? ''}》${wd == null || wd.key.author.isEmpty ? '佚名' : wd.key.author}');
    for (final m in g.members) {
      if (identical(m, g.winner)) continue;
      final d = details[m.rel];
      sb.writeln('  删除  ${m.rel}  ${m.hasNotes ? '有注释' : '无注释'}'
          '  《${d?.key.title ?? ''}》${d == null || d.key.author.isEmpty ? '佚名' : d.key.author}');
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
    stderr.writeln('dedup: 已删除 $deleted 个文件（失败 $failed）（${sw.elapsed.inSeconds}s）');
  } else {
    stderr.writeln('dedup: 未加 --delete 或 --dry-run，未删除任何文件'
        '（将删 ${doomed.length} 个）');
  }
  stdout.writeln('dedup 完成: 扫描 $total，重复组 ${groups.length}，'
      '预计删除 ${doomed.length} 个${delete && !dryRun ? '（已删除）' : ''}');
}