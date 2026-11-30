/// GSPK 运行时读取器。
///
/// 启动时把整个 pack（~44MB）载入内存并解析 meta（isolate 内完成），
/// 之后所有读取都在内存中进行：详情页按需解压 1-2 个 chunk，带 LRU 缓存。
library;

import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:isolate' show Isolate, TransferableTypedData;
import 'dart:math';
import 'dart:typed_data';

import 'package:gs_reader/data/gspk_format.dart';
import 'package:gs_reader/data/native_crypto.dart';
import 'package:gs_reader/data/s2t.dart';

/// 列表/搜索用的轻量条目。
class PoemItem {
  PoemItem(this.index, this.collectionId, this.title, this.author);
  final int index;
  final int collectionId;
  final String title;
  final String author;
}

/// 详情页完整内容。
class Poem {
  Poem({
    required this.index,
    required this.collection,
    required this.title,
    required this.author,
    required this.paragraphs,
    this.notes = const [],
  });
  final int index;
  final String collection;
  final String title;
  final String author;
  final List<String> paragraphs;
  final List<String> notes;
}

/// isolate 内解析 meta 的结果（全为紧凑结构，常驻内存 ~25MB）。
class ParsedMeta {
  ParsedMeta(
    this.collections,
    this.authors,
    this.normTitles,
    this.titleUtf16Prefix,
    this.normAuthors,
    this.authorUtf16Prefix,
    this.collIds,
    this.titleOffs,
    this.titleLens,
    this.authorIds,
    this.textOffs,
    this.textLens,
    this.titleBlob,
    this.chunkTable,
    this.chunkSize,
  );
  final List<String> collections;
  final List<String> authors;
  final String normTitles; // 归一化标题大字符串（搜索空间）
  final Uint32List titleUtf16Prefix; // 每条标题在 normTitles 中的 UTF-16 起始位
  final String normAuthors;
  final Uint32List authorUtf16Prefix;
  final Uint8List collIds;
  final Uint32List titleOffs;
  final Uint16List titleLens;
  final Uint32List authorIds;
  final Uint32List textOffs;
  final Uint32List textLens;
  final Uint8List titleBlob; // 原文标题（展示用，按需解码）
  final Uint64List chunkTable;
  final int chunkSize;
}

class GspkReader {
  GspkReader._(this._bytes, this._meta,
      {required bool encrypted, required Uint8List salt})
      : _encrypted = encrypted,
        _salt = salt;

  final Uint8List _bytes;
  final ParsedMeta _meta;
  final bool _encrypted;
  final Uint8List _salt;

  static const int _chunkCacheCap = 32;

  /// 从字节加载（app 与单测共用；meta 在独立 isolate 解析）。
  static Future<GspkReader> loadFromBytes(Uint8List bytes,
      {required S2T s2t}) async {
    final header = Gspk.parseHeader(bytes); // 快速失败
    final encrypted = Gspk.isEncrypted(header);
    final salt = encrypted ? Gspk.packSalt(bytes) : Uint8List(0);
    final transferable = TransferableTypedData.fromList([bytes]);
    final meta = await Isolate.run(() => _parseMeta((transferable, s2t)));
    return GspkReader._(bytes, meta, encrypted: encrypted, salt: salt);
  }

  int get itemCount => _meta.collIds.length;
  int get collectionCount => _meta.collections.length;
  List<String> get collections => _meta.collections;

  /// 是否为 v2 加密包（供全文搜索 isolate 传参）。
  bool get encrypted => _encrypted;

  /// v2 包的 per-pack salt（未加密包为空）。
  Uint8List get packSalt => _salt;

  String collectionName(int id) => _meta.collections[id];
  String titleAt(int i) => utf8.decode(_meta.titleBlob
      .sublist(_meta.titleOffs[i], _meta.titleOffs[i] + _meta.titleLens[i]));
  String authorAt(int i) => _meta.authors[_meta.authorIds[i]];

  PoemItem itemAt(int i) =>
      PoemItem(i, _meta.collIds[i], titleAt(i), authorAt(i));

  /// 供 SearchService 使用的内部结构。
  ParsedMeta get meta => _meta;
  Uint8List get bytesForSearch => _bytes;

  late final List<List<int>> _collectionIndex = _buildCollectionIndex();
  List<int> itemsOfCollection(int id) => _collectionIndex[id];

  /// 作者 id → 条目下标列表。
  late final List<List<int>> authorIndex = _buildAuthorIndex();

  List<List<int>> _buildCollectionIndex() {
    final lists = List.generate(_meta.collections.length, (_) => <int>[]);
    for (var i = 0; i < _meta.collIds.length; i++) {
      lists[_meta.collIds[i]].add(i);
    }
    return lists;
  }

  List<List<int>> _buildAuthorIndex() {
    final lists = List.generate(_meta.authors.length, (_) => <int>[]);
    for (var i = 0; i < _meta.authorIds.length; i++) {
      lists[_meta.authorIds[i]].add(i);
    }
    return lists;
  }

  // ---- chunk 读取与 LRU ----
  final Map<int, Uint8List> _chunkCache = {};

  Uint8List _chunkRaw(int c) {
    final cached = _chunkCache[c];
    if (cached != null) {
      _chunkCache.remove(c);
      _chunkCache[c] = cached; // 触碰置新
      return cached;
    }
    final off = _meta.chunkTable[c];
    final bd = ByteData.sublistView(_bytes, off);
    // v1: [compLen][uncompLen][zlib]；v2: [blobLen][uncompLen][nonce|AES-CTR(zlib)|tag]
    final len0 = bd.getUint32(0, Endian.little);
    final compressed = _encrypted
        ? NativeCrypto.decrypt(
            _salt, Uint8List.sublistView(_bytes, off + 8, off + 8 + len0))
        : Uint8List.fromList(_bytes.sublist(off + 8, off + 8 + len0));
    final raw = Uint8List.fromList(ZLibCodec().decode(compressed));
    if (_chunkCache.length >= _chunkCacheCap) {
      _chunkCache.remove(_chunkCache.keys.first);
    }
    _chunkCache[c] = raw;
    return raw;
  }

  /// 读取整篇正文（含注释切分）。
  Poem readPoem(int i) {
    final text = _readText(i);
    List<String> paragraphs;
    List<String> notes = const [];
    final sentinel = String.fromCharCode(Gspk.notesSentinel);
    final sIdx = text.indexOf(sentinel);
    if (sIdx >= 0) {
      paragraphs = text
          .substring(0, sIdx)
          .split('\n')
          .where((s) => s.isNotEmpty)
          .toList();
      notes = text
          .substring(sIdx + sentinel.length)
          .split('\n')
          .where((s) => s.isNotEmpty)
          .toList();
    } else {
      paragraphs = text.split('\n').where((s) => s.isNotEmpty).toList();
    }
    return Poem(
      index: i,
      collection: collectionName(_meta.collIds[i]),
      title: titleAt(i),
      author: authorAt(i),
      paragraphs: paragraphs,
      notes: notes,
    );
  }

  String _readText(int i) {
    final start = _meta.textOffs[i];
    final end = start + _meta.textLens[i];
    final size = _meta.chunkSize;
    final first = start ~/ size;
    final last = (end - 1) ~/ size;
    if (first == last) {
      final raw = _chunkRaw(first);
      return utf8.decode(raw.sublist(start - first * size, end - first * size));
    }
    final buf = BytesBuilder(copy: false);
    for (var c = first; c <= last; c++) {
      final cStart = c * size;
      final from = start > cStart ? start - cStart : 0;
      final to = end < (c + 1) * size ? end - cStart : size;
      buf.add(_chunkRaw(c).sublist(from, to));
    }
    return utf8.decode(buf.takeBytes());
  }

  /// 随机一首。
  Poem randomPoem({int? seed}) {
    final rnd = seed != null ? Random(seed) : Random();
    return readPoem(rnd.nextInt(itemCount));
  }

  /// 供全文搜索 worker 使用的数据快照（Transferable，只读）。
  TransferableTypedData transferBytes() =>
      TransferableTypedData.fromList([_bytes]);
}

/// isolate 入口：解压（含按需解密）meta 块并构建扁平索引。
ParsedMeta _parseMeta((TransferableTypedData, S2T) args) {
  final (transferable, s2t) = args;
  final bytes = transferable.materialize().asUint8List();
  final header = Gspk.parseHeader(bytes);
  final metaComp = header['metaCompressed']!;
  final headerLen = Gspk.headerSizeFor(header['version']!);
  final compressedMeta = Gspk.isEncrypted(header)
      ? NativeCrypto.decrypt(
          Gspk.packSalt(bytes),
          Uint8List.sublistView(
              bytes, headerLen, headerLen + metaComp + Gspk.blobOverhead))
      : Uint8List.fromList(
          bytes.sublist(headerLen, headerLen + metaComp));
  final metaRaw = Uint8List.fromList(ZLibCodec().decode(compressedMeta));
  final bd = ByteData.sublistView(metaRaw);
  var p = 0;

  String readStr() {
    final len = bd.getUint16(p, Endian.little);
    p += 2;
    final s = utf8.decode(metaRaw.sublist(p, p + len));
    p += len;
    return s;
  }

  final collections = <String>[];
  for (var i = 0; i < header['collectionCount']!; i++) {
    collections.add(readStr());
  }
  final authors = <String>[];
  for (var i = 0; i < header['authorCount']!; i++) {
    authors.add(readStr());
  }
  final titleLen = bd.getUint32(p, Endian.little);
  p += 4;
  final titleBlob = Uint8List.fromList(metaRaw.sublist(p, p + titleLen));
  p += titleLen;
  final normLen = bd.getUint32(p, Endian.little);
  p += 4;
  final normBlob = Uint8List.sublistView(metaRaw, p, p + normLen);
  p += normLen;

  final n = header['itemCount']!;
  final collIds = Uint8List(n);
  final titleOffs = Uint32List(n);
  final titleLens = Uint16List(n);
  final authorIds = Uint32List(n);
  final textOffs = Uint32List(n);
  final textLens = Uint32List(n);
  for (var i = 0; i < n; i++) {
    final o = p + i * Gspk.recordSize;
    collIds[i] = metaRaw[o];
    titleOffs[i] = bd.getUint32(o + 1, Endian.little);
    titleLens[i] = bd.getUint16(o + 5, Endian.little);
    authorIds[i] = bd.getUint32(o + 7, Endian.little);
    textOffs[i] = bd.getUint32(o + 11, Endian.little);
    textLens[i] = bd.getUint32(o + 15, Endian.little);
  }

  // 归一化标题大字符串 + UTF-16 前缀（等长变换 ⇒ 字节 offset 通用）。
  final normTitles = utf8.decode(normBlob);
  final titleUtf16Prefix = Uint32List(n);
  var u16 = 0;
  for (var i = 0; i < n; i++) {
    titleUtf16Prefix[i] = u16;
    u16 += utf8
        .decode(normBlob.sublist(titleOffs[i], titleOffs[i] + titleLens[i]))
        .length;
  }

  // 作者归一化（量小）：串接成大字符串 + 前缀，供搜索。
  final authorUtf16Prefix = Uint32List(authors.length);
  final normAuthorParts = <String>[];
  var au = 0;
  for (var i = 0; i < authors.length; i++) {
    authorUtf16Prefix[i] = au;
    final s = s2t.normalize(authors[i]);
    normAuthorParts.add(s);
    au += s.length;
  }

  return ParsedMeta(
    collections,
    authors,
    normTitles,
    titleUtf16Prefix,
    normAuthorParts.join(),
    authorUtf16Prefix,
    collIds,
    titleOffs,
    titleLens,
    authorIds,
    textOffs,
    textLens,
    titleBlob,
    _readChunkTable(bytes, header),
    header['chunkSize']!,
  );
}

Uint64List _readChunkTable(Uint8List bytes, Map<String, int> header) {
  final tableOffset = Gspk.chunkTableOffset(header);
  final bd = ByteData.sublistView(bytes, tableOffset);
  final count = header['chunkCount']!;
  final table = Uint64List(count);
  for (var i = 0; i < count; i++) {
    table[i] = bd.getUint64(i * 8, Endian.little);
  }
  return table;
}
