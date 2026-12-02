/// 清单行解析 + 语料模糊匹配（「批量导入收藏」用）。
///
/// 输入形如「标题 作者」（分隔符兼容 tab / 连续空格 / ／ — | / 单空格；
/// 无作者时整行为标题）。匹配空间：S2T 归一化 + flatten（去空白与间隔号），
/// 标题按 词牌·副题 分段比较，作者走精确/别名/包含/相似度四级。
/// 匹配在 isolate 内批量执行（meta 与 S2T 均为纯数据可拷贝发送）。
library;

import 'dart:isolate';
import 'dart:convert' show utf8;

import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/s2t.dart';
import 'package:gs_reader/data/text_sim.dart';

/// 作者别名表：异名同人的语料残留（双向归一后比较）。
const Map<String, String> kAuthorAliases = {
  '唐温如': '唐珙', // 元末诗人唐珙（唐温如），全唐诗库署「唐温如」
  '李璟': '嗣主璟', // 南唐中主，全唐诗库署「嗣主璟」
};

/// 标题别名表：同篇异名的常用俗称（键值均为归一化去间隔号串）。
const Map<String, String> kTitleAliases = {
  '过洞庭': '题龙阳县青草湖', // 唐珙「西风吹老洞庭波」一名《过洞庭》
  '临路歌': '临终歌', // 李白绝笔，《临路歌》为《临终歌》之讹
};

/// 单行匹配状态。
enum LineStatus {
  autoSelected, // 高置信唯一命中，已默认勾选
  ambiguous, // 多候选（≥2 强候选），需人工挑选
  lowScore, // 仅弱候选（相似度不足），需人工确认
  notFound, // 无候选
}

/// 清单行解析结果。
class ParsedLine {
  ParsedLine({required this.raw, required this.title, this.author});
  final String raw; // 用户原文（去首尾空白）
  final String title;
  final String? author;
}

/// 匹配候选。
class PoemMatchCandidate {
  PoemMatchCandidate({
    required this.index,
    required this.title,
    required this.author,
    required this.collection,
    required this.titleScore,
    required this.authorScore,
    required this.score,
  });
  final int index;
  final String title;
  final String author;
  final String collection;
  final double titleScore;
  final double authorScore;
  final double score;
}

/// 单行匹配结果（candidates 按 score 降序，≤topN）。
class PoemMatchResult {
  PoemMatchResult(this.line, this.status, this.candidates, {this.selected});
  final ParsedLine line;
  final LineStatus status;
  final List<PoemMatchCandidate> candidates;

  /// autoSelected 时非空；ambiguous/lowScore 时为 UI 当前选择（默认首位）。
  PoemMatchCandidate? selected;
}

class PoemMatcher {
  /// App 侧：经 GspkReader 构造。
  PoemMatcher(this._reader, this._s2t);

  /// isolate 侧：仅凭 meta 构造（不触碰 GspkReader 的文件句柄）。
  PoemMatcher.fromMeta(ParsedMeta meta, S2T s2t)
      : _reader = null,
        _meta = meta,
        _s2t = s2t;

  final GspkReader? _reader;
  ParsedMeta? _meta;
  final S2T _s2t;

  ParsedMeta get meta => _reader?.meta ?? _meta!;

  // ---- 归一化缓存（跨多行复用） ----
  List<String>? _normTitlesCache;
  List<String>? _normAuthorsCache;

  /// 每条目的归一化标题切片（末条 end = normTitles.length）。
  List<String> get normTitles => _normTitlesCache ??= () {
        final m = meta;
        final norm = m.normTitles;
        final prefix = m.titleUtf16Prefix;
        return List<String>.generate(m.collIds.length, (i) {
          final end =
              i + 1 < prefix.length ? prefix[i + 1] : norm.length;
          return norm.substring(prefix[i], end);
        }, growable: false);
      }();

  /// 每个作者 id 的归一化作者名（剥朝代括号 + flatten）。
  List<String> get normAuthors => _normAuthorsCache ??= () {
        final authors = meta.authors;
        return List<String>.generate(authors.length, (i) {
          final raw = stripAuthorParen(authors[i]);
          return _s2t.normalize(flattenForMatch(raw));
        }, growable: false);
      }();

  // ---- 行解析 ----

  /// 解析多行清单。分隔规则：
  /// 1) tab / 连续空格 / ／ / — / － / | → 标题+作者；
  /// 2) 单空格：末段 ≤5 字且不含间隔号 → 作者；
  /// 3) 整行无空格但含间隔号：后段精确命中作者集合才拆分；
  /// 4) 其余整行为标题（author=null）。
  List<ParsedLine> parseLines(String input) {
    final authorSet = normAuthors.toSet();
    final results = <ParsedLine>[];
    for (var raw in input.split('\n')) {
      raw = raw.trim();
      if (raw.isEmpty) continue;
      // 去行首序号（1. / 1、 / (1)）与书名号。
      raw = raw.replaceFirst(
          RegExp(r'^[（(]?[0-9０-９一二三四五六七八九十]{1,3}[.、)）]\s*'), '');
      raw = raw.replaceAll(RegExp(r'[《》「」『』《》""]'), ' ');
      raw = raw.trim();
      if (raw.isEmpty) continue;

      // 1) 强分隔符。
      var parts = raw.split(RegExp(r'\t| {2,}|／|—+|－+|\||：|:'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (parts.length >= 2) {
        final author = parts.last;
        results.add(ParsedLine(
            raw: raw,
            title: parts.sublist(0, parts.length - 1).join(' '),
            author: author));
        continue;
      }

      // 2) 单空格：末段似作者。
      parts = raw.split(RegExp(r'\s+')).toList();
      if (parts.length >= 2) {
        final last = parts.last.trim();
        if (last.isNotEmpty &&
            last.runes.length <= 5 &&
            !kTitleSepRe.hasMatch(last)) {
          results.add(ParsedLine(
              raw: raw,
              title: parts.sublist(0, parts.length - 1).join(' '),
              author: last));
          continue;
        }
      }

      // 3) 无空格含间隔号：后段命中作者集合才拆。
      final sepMatch = kTitleSepRe.firstMatch(raw);
      if (raw.split(kTitleSepRe).length >= 2) {
        final idx = sepMatch!.start;
        final tail = raw.substring(idx + 1).trim();
        final tailNorm = _s2t.normalize(flattenForMatch(tail));
        if (tailNorm.isNotEmpty && authorSet.contains(tailNorm)) {
          results.add(ParsedLine(
              raw: raw, title: raw.substring(0, idx), author: tail));
          continue;
        }
      }

      // 4) 整行为标题。
      results.add(ParsedLine(raw: raw, title: raw));
    }
    return results;
  }

  // ---- 批量匹配 ----

  /// 批量匹配（isolate 执行；meta/S2T 拷贝发送，异常时回退主 isolate）。
  Future<List<PoemMatchResult>> matchAll(List<ParsedLine> lines,
      {int topN = 5}) async {
    final m = meta;
    final s2t = _s2t;
    try {
      // 闭包只捕获可发送的纯数据（ParsedMeta/S2T），不得捕获 this（含 reader）。
      return await Isolate.run(() {
        final worker = PoemMatcher.fromMeta(m, s2t);
        return worker.matchAllLocal(lines, topN: topN);
      });
    } catch (_) {
      return matchAllLocal(lines, topN: topN);
    }
  }

  /// 主 isolate 批量匹配（worker 内部与回退路径共用）。
  List<PoemMatchResult> matchAllLocal(List<ParsedLine> lines, {int topN = 5}) {
    return [for (final l in lines) matchOne(l, topN: topN)];
  }

  /// 单行匹配。
  PoemMatchResult matchOne(ParsedLine line, {int topN = 5}) {
    final cands = _candidates(line, topN: topN);
    PoemMatchCandidate? best = cands.isEmpty ? null : cands.first;

    LineStatus status;
    if (best == null || best.titleScore < 0.35) {
      status = LineStatus.notFound;
    } else if (best.titleScore >= 0.9 &&
        (cands.length < 2 ||
            best.score - cands[1].score >= 0.15 ||
            cands[1].titleScore < 0.6)) {
      status = LineStatus.autoSelected;
    } else if (best.score >= 0.55) {
      status = LineStatus.ambiguous;
    } else {
      status = LineStatus.lowScore;
    }
    return PoemMatchResult(line, status, cands,
        selected: status == LineStatus.notFound ? null : best);
  }

  // ---- 评分 ----

  /// 候选收集：有作者先按作者过滤（几乎零成本），再并集全标题扫描兜底。
  List<PoemMatchCandidate> _candidates(ParsedLine line, {int topN = 5}) {
    // 查询标题保留间隔号（词牌·副题 分段比较依赖它），仅去空白。
    final qTitle = _s2t.normalize(line.title.replaceAll(RegExp(r'\s+'), ''));
    if (qTitle.isEmpty) return const [];
    // 标题别名（同篇异名）：为空时并取别名一并比较。
    final aliasKey = flattenForMatch(qTitle);
    final qAlias = kTitleAliases.containsKey(aliasKey)
        ? _s2t.normalize(kTitleAliases[aliasKey]!)
        : null;
    // 斜杠多名（如 南歌子词二首/新添声杨柳枝词）：任一段可独立命中。
    final qParts = [
      for (final p in qTitle.split('/'))
        if (p.trim().isNotEmpty) p.trim()
    ];

    final qAuthorRaw = line.author?.trim() ?? '';
    final qAuthor = qAuthorRaw.isEmpty
        ? ''
        : _s2t.normalize(
            flattenForMatch(stripAuthorParen(qAuthorRaw)));

    // 作者筛选集（authorId → 作者分）。
    var authorPool = <int, double>{};
    var hasStrongAuthor = false;
    if (qAuthor.isNotEmpty) {
      for (var id = 0; id < normAuthors.length; id++) {
        final s = _authorScore(qAuthor, normAuthors[id]);
        if (s >= 0.5) {
          authorPool[id] = s;
          if (s >= 0.9) hasStrongAuthor = true;
        }
      }
    }

    final scored = <PoemMatchCandidate>[];
    final n = normTitles.length;
    final authorsOfItem = meta.authorIds;
    final collIds = meta.collIds;
    final seen = <int>{};

    void consider(int i) {
      if (!seen.add(i)) return;
      var tScore = _titleScore(qTitle, normTitles[i]);
      if (qAlias != null) {
        final s = _titleScore(qAlias, normTitles[i]);
        if (s > tScore) tScore = s;
      }
      for (final part in qParts) {
        if (qParts.length > 1) {
          final s = _titleScore(part, normTitles[i]);
          if (s > tScore) tScore = s;
        }
      }
      if (tScore <= 0) return;
      final aId = authorsOfItem[i];
      final aScore =
          qAuthor.isEmpty ? 0.5 : (authorPool[aId] ?? 0.0);
      // 作者不匹配时不直接淘汰：降权保留（清单作者写法常与库不一致）。
      final score = qAuthor.isEmpty
          ? tScore
          : tScore * 0.85 + aScore * 0.15;
      scored.add(PoemMatchCandidate(
        index: i,
        title: _rawTitle(i),
        author: meta.authors[aId],
        collection: meta.collections[collIds[i]],
        titleScore: tScore,
        authorScore: aScore,
        score: score,
      ));
    }

    if (authorPool.isNotEmpty) {
      // 作者索引 → 只在相关条目内算分（统一为 id→下标表，缓存复用）。
      final authorIndex = _authorIndexLookup();
      for (final id in authorPool.keys) {
        for (final i in authorIndex[id] ?? const <int>[]) {
          consider(i);
        }
      }
    }
    // 全标题兜底（无作者 / 作者池弱 / 候选不足时）。
    if (authorPool.isEmpty || !hasStrongAuthor || scored.length < topN) {
      for (var i = 0; i < n; i++) {
        consider(i);
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(topN).toList();
  }

  /// 作者评分：别名双向归一后 精确 1.0 > 互为子串 0.8 > 相似度（<0.5 视为不同人=0）。
  double _authorScore(String q, String a) {
    if (q.isEmpty || a.isEmpty) return 0.5;
    final qc = kAuthorAliases[q] ?? q;
    final ac = kAuthorAliases[a] ?? a;
    if (qc == ac) return 1.0;
    if (ac.contains(qc) || qc.contains(ac)) return 0.8;
    final s = runeSimilarity(qc, ac);
    return s >= 0.5 ? s : 0.0;
  }

  /// 标题评分（q/t 均为归一化串，含间隔号与空白）：
  /// 全等 1.0 > 去间隔号全等 0.98 > 查询=词牌、库题为 词牌·副题 0.92 >
  /// 前缀包含（0.9×长度比）> 子串包含（0.85×长度比）>
  /// 词牌·副题分段加权 > 纯相似度。
  double _titleScore(String q, String t) {
    if (q.isEmpty || t.isEmpty) return 0;
    if (q == t) return 1.0;
    final qFlat = flattenForMatch(q);
    final tFlat = flattenForMatch(t);
    if (qFlat.isEmpty || tFlat.isEmpty) return 0;
    if (qFlat == tFlat) return 0.98;
    // 查询为裸词牌、库题为 词牌·副题：词牌段完全一致即强匹配。
    final ti = t.indexOf(kTitleSepRe);
    if (ti > 0 && qFlat == flattenForMatch(t.substring(0, ti))) return 0.92;
    // 多段查询（如 国风·周南·汉广）任一段与无副题库题全等 → 强匹配。
    if (ti < 0 && q.indexOf(kTitleSepRe) > 0) {
      for (final seg in q.split(kTitleSepRe)) {
        if (seg.isNotEmpty && flattenForMatch(seg) == tFlat) return 0.9;
      }
    }
    if (tFlat.startsWith(qFlat) || qFlat.startsWith(tFlat)) {
      return 0.9 * _lenRatio(qFlat, tFlat);
    }
    if (tFlat.contains(qFlat) || qFlat.contains(tFlat)) {
      return 0.85 * _lenRatio(qFlat, tFlat);
    }
    final qi = q.indexOf(kTitleSepRe);
    if (qi > 0 && ti > 0 && qi < q.length - 1 && ti < t.length - 1) {
      final brand = flattenForMatch(q.substring(0, qi)) ==
              flattenForMatch(t.substring(0, ti))
          ? 1.0
          : runeSimilarity(
              flattenForMatch(q.substring(0, qi)),
              flattenForMatch(t.substring(0, ti)));
      final sub = runeSimilarity(
          flattenForMatch(q.substring(qi + 1)),
          flattenForMatch(t.substring(ti + 1)));
      return brand * 0.75 + sub * 0.25;
    }
    return runeSimilarity(qFlat, tFlat);
  }

  double _lenRatio(String a, String b) {
    final shorter = a.length < b.length ? a.length : b.length;
    final longer = a.length > b.length ? a.length : b.length;
    return longer == 0 ? 0 : shorter / longer;
  }

  // ---- meta 辅助 ----

  String _rawTitle(int i) {
    final m = meta;
    final start = m.titleOffs[i];
    final end = start + m.titleLens[i];
    return utf8.decode(m.titleBlob.sublist(start, end));
  }

  /// 作者 id → 条目下标表（reader 自带索引或由 meta 构建，缓存复用）。
  Map<int, List<int>>? _authorIndexCache;
  Map<int, List<int>> _authorIndexLookup() {
    return _authorIndexCache ??= () {
      final r = _reader;
      if (r != null) {
        final built = r.authorIndex;
        return <int, List<int>>{
          for (var id = 0; id < built.length; id++) id: built[id],
        };
      }
      final ids = meta.authorIds;
      final lists = <int, List<int>>{};
      for (var i = 0; i < ids.length; i++) {
        lists.putIfAbsent(ids[i], () => <int>[]).add(i);
      }
      return lists;
    }();
  }
}
