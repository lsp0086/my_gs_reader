/// 搜索服务：标题/作者即时搜索（毫秒级）+ 全文搜索（isolate 扫描）。
///
/// 归一化空间：语料标题在打包时已按 S2T.normalize 归一化（繁→简、ASCII 小写），
/// 查询词同样归一化后在大字符串上做子串匹配；全文搜索额外展开繁体变体。
library;

import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:isolate' show Isolate, TransferableTypedData;
import 'dart:typed_data';

import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/native_crypto.dart';
import 'package:gs_reader/data/s2t.dart';
import 'package:gs_reader/data/text_sim.dart';

class SearchHit {
  SearchHit(this.index,
      {this.titleHit = false, this.authorHit = false, this.isFuzzy = false});
  final int index;
  final bool titleHit;
  final bool authorHit;

  /// 模糊回退命中（子串零命中时的标题相似度匹配）。
  final bool isFuzzy;
}

class SearchService {
  SearchService(this._reader, this._s2t);

  final GspkReader _reader;
  final S2T _s2t;

  /// 即时搜索：标题/作者子串匹配。
  /// 排序（兜底 limit 前的重排）：标题精确等值 > 标题前缀 > 标题包含 > 作者命中，
  /// 避免高频词（水调歌头/满江红/清明/登高）的子串噪声把目标名篇挤出前 limit 条。
  List<SearchHit> quickSearch(String query, {int limit = 120}) {
    final norm = _s2t.normalize(query.trim());
    if (norm.isEmpty) return const [];
    final meta = _readerMeta();
    final titleHits = <SearchHit>[];
    final authorHits = <SearchHit>[];
    final seen = <int>{};

    // 标题：在归一化标题大字符串上反复定位（预采集 limit*8，供重排挑选）。
    final collectCap = limit * 8;
    var from = 0;
    while (titleHits.length < collectCap) {
      final p = meta.normTitles.indexOf(norm, from);
      if (p < 0) break;
      from = p + norm.length;
      final i = _itemForPrefixPos(meta.titleUtf16Prefix, p);
      if (i >= 0 && seen.add(i)) {
        titleHits.add(SearchHit(i, titleHit: true));
      }
    }
    // 作者。
    from = 0;
    while (authorHits.length < collectCap) {
      final p = meta.normAuthors.indexOf(norm, from);
      if (p < 0) break;
      from = p + norm.length;
      final id = _itemForPrefixPos(meta.authorUtf16Prefix, p);
      if (id < 0) continue;
      for (final i in _reader.authorIndex[id]) {
        if (authorHits.length >= collectCap) break;
        if (seen.add(i)) authorHits.add(SearchHit(i, authorHit: true));
      }
    }
    if (titleHits.isEmpty && authorHits.isEmpty) {
      // 子串零命中：回退模糊标题匹配（≥2 字才触发）。
      if (norm.length >= 2) return _fuzzyTitleSearch(norm);
      return const [];
    }
    // 重排：标题等值 > 标题前缀 > 其余标题命中 > 作者命中。
    final exact = <SearchHit>[], prefix = <SearchHit>[], rest = <SearchHit>[];
    for (final h in titleHits) {
      final t = _normTitleAt(h.index);
      if (t == norm) {
        exact.add(h);
      } else if (t.startsWith(norm)) {
        prefix.add(h);
      } else {
        rest.add(h);
      }
    }
    return [
      ...exact,
      ...prefix,
      ...rest,
      ...authorHits,
    ].take(limit).toList();
  }

  /// 条目归一化标题切片（懒缓存，重排时用）。
  List<String>? _normTitleCache;

  String _normTitleAt(int i) {
    final m = _readerMeta();
    final cache = _normTitleCache ??= _normTitles();
    return cache[i];
  }

  // ---- 模糊标题回退 ----

  List<String>? _normTitleList;

  /// 每条目的归一化标题切片（末条 end = normTitles.length）。
  List<String> _normTitles() {
    final m = _readerMeta();
    return _normTitleList ??= List<String>.generate(m.collIds.length, (i) {
      final norm = m.normTitles;
      final prefix = m.titleUtf16Prefix;
      final end = i + 1 < prefix.length ? prefix[i + 1] : norm.length;
      return norm.substring(prefix[i], end);
    }, growable: false);
  }

  /// 模糊标题回退：全标题相似度扫描（含去间隔号比较），≥0.60 取 top 12。
  /// 仅在子串零命中时触发；单次全扫约 10–30ms，主 isolate 可接受。
  List<SearchHit> _fuzzyTitleSearch(String norm,
      {int limit = 12, double minScore = 0.6}) {
    final titles = _normTitles();
    final normFlat = flattenForMatch(norm);
    final scored = <(int, double)>[];
    for (var i = 0; i < titles.length; i++) {
      final t = titles[i];
      if (t.isEmpty) continue;
      final tFlat = flattenForMatch(t);
      var s = runeSimilarity(norm, t);
      final sf = runeSimilarity(normFlat, tFlat);
      if (sf > s) s = sf;
      // 词牌·副题：查询与词牌段比较（牌名错字场景）。
      final ti = t.indexOf(kTitleSepRe);
      if (ti > 0) {
        final sb =
            runeSimilarity(normFlat, flattenForMatch(t.substring(0, ti)));
        if (sb > s) s = sb;
      }
      if (s >= minScore) scored.add((i, s));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return [
      for (final (i, _) in scored.take(limit))
        SearchHit(i, titleHit: true, isFuzzy: true)
    ];
  }

  /// 全文搜索：isolate 内按 chunk 解压扫描正文，返回条目下标列表。
  Future<List<int>> fullTextSearch(String query, {int limit = 80}) async {
    final norm = _s2t.normalize(query.trim());
    if (norm.length < 2) return const []; // 全文检索至少两字
    final variants = <String>{norm, _s2t.toTraditional(norm)}..removeWhere((s) => s.isEmpty);
    final args = _FullTextArgs(
      transferable: TransferableTypedData.fromList([_readerBytes]),
      variants: variants.toList(),
      textOffs: _readerMeta().textOffs,
      textLens: _readerMeta().textLens,
      chunkTable: _readerMeta().chunkTable,
      chunkSize: _readerMeta().chunkSize,
      encrypted: _reader.encrypted,
      salt: _reader.packSalt,
      limit: limit,
    );
    return Isolate.run(() => _scanFullText(args));
  }

  // ---- 内部 ----

  Uint8List get _readerBytes => _reader.bytesForSearch;

  ParsedMeta _readerMeta() => _reader.meta;

  /// UTF-16 位置 → 所属条目下标（前缀二分）。
  static int _itemForPrefixPos(Uint32List prefix, int pos) {
    var lo = 0, hi = prefix.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (prefix[mid] <= pos) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }
}

class _FullTextArgs {
  _FullTextArgs({
    required this.transferable,
    required this.variants,
    required this.textOffs,
    required this.textLens,
    required this.chunkTable,
    required this.chunkSize,
    required this.encrypted,
    required this.salt,
    required this.limit,
  });
  final TransferableTypedData transferable;
  final List<String> variants;
  final Uint32List textOffs;
  final Uint32List textLens;
  final Uint64List chunkTable;
  final int chunkSize;
  final bool encrypted;
  final Uint8List salt;
  final int limit;
}

/// isolate 入口：顺序解压 chunk，粗筛（chunk 级 contains）后精查（条目级）。
/// 注意：textOffs/textLens 均为字节偏移；chunk 边界运算留在字节空间，
/// 字符串匹配仅在解码后的完整条目文本上进行。
List<int> _scanFullText(_FullTextArgs args) {
  final bytes = args.transferable.materialize().asUint8List();
  final offs = args.textOffs;
  final lens = args.textLens;
  final n = offs.length;
  final results = <int>[];
  final chunkBytesCache = <int, Uint8List>{};

  Uint8List chunkBytes(int c) {
    final cached = chunkBytesCache[c];
    if (cached != null) return cached;
    final off = args.chunkTable[c];
    final bd = ByteData.sublistView(bytes, off);
    final len0 = bd.getUint32(0, Endian.little);
    // v2: [blobLen][uncompLen][nonce|AES-CTR(zlib)|tag]；v1: [compLen][uncompLen][zlib]
    final compressed = args.encrypted
        ? NativeCrypto.decrypt(
            args.salt, Uint8List.sublistView(bytes, off + 8, off + 8 + len0))
        : Uint8List.fromList(bytes.sublist(off + 8, off + 8 + len0));
    final raw = Uint8List.fromList(ZLibCodec().decode(compressed));
    if (chunkBytesCache.length >= 4) {
      chunkBytesCache.remove(chunkBytesCache.keys.first);
    }
    chunkBytesCache[c] = raw;
    return raw;
  }

  String itemText(int i) {
    final start = offs[i];
    final end = start + lens[i];
    final size = args.chunkSize;
    final first = start ~/ size;
    final last = (end - 1) ~/ size;
    final buf = BytesBuilder(copy: false);
    for (var c = first; c <= last; c++) {
      final cStart = c * size;
      final raw = chunkBytes(c);
      final from = start > cStart ? start - cStart : 0;
      final to = end < cStart + raw.length ? end - cStart : raw.length;
      buf.add(raw.sublist(from, to));
    }
    return utf8.decode(buf.takeBytes());
  }

  var ptr = 0;
  for (var c = 0; c < args.chunkTable.length; c++) {
    final raw = chunkBytes(c);
    final cStart = c * args.chunkSize;
    final cEnd = cStart + raw.length;
    // 粗筛：chunk 按 256KB 字节边界切割，两端可能截断多字节字符，
    // 用 allowMalformed 容忍边界残缺；精确匹配在条目级（合法字符范围）完成。
    final coarse = utf8.decode(raw, allowMalformed: true);
    if (!args.variants.any(coarse.contains)) continue;
    while (ptr < n && offs[ptr] + lens[ptr] <= cStart) {
      ptr++;
    }
    var j = ptr;
    while (j < n && offs[j] < cEnd) {
      if (offs[j] + lens[j] > cStart) {
        final text = itemText(j);
        if (args.variants.any(text.contains)) {
          results.add(j);
          if (results.length >= args.limit) return results;
        }
      }
      j++;
    }
  }
  return results;
}
