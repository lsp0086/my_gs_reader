/// GSPK 打包核心：扫描语料 → 去重 → 生成二进制 pack → 回读自校验。
///
/// Dart 端负责语料扫描/zlib 压缩（dart:io ZLibCodec）；加密走 native 库
/// （native_crypto.dart → gs_crypto），供 CLI（pack.dart）与单测复用。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:gs_reader/data/gspk_format.dart';
import 'package:gs_reader/data/native_crypto.dart';
import 'package:gs_reader/data/s2t.dart';

class CorpusItem {
  CorpusItem(this.collection, this.title, this.author, this.paragraphs,
      [this.notes = const []]);
  final String collection;
  final String title;
  final String author;
  final List<String> paragraphs;
  final List<String> notes;

  /// 正文 blob 内容：paragraphs 以 \n 连接；注释以哨兵行追加。
  String get blobText {
    final main = paragraphs.join('\n');
    if (notes.isEmpty) return main;
    return '$main${String.fromCharCode(Gspk.notesSentinel)}${notes.join('\n')}';
  }
}

class PackStats {
  final Map<String, int> perCollection = {};
  final Map<String, int> perCollectionUnique = {};
  int totalParsed = 0;
  int duplicates = 0;
  int skippedEmpty = 0;
  final List<String> warnings = [];
  int packSize = 0;
  int metaCompressed = 0;
  int textCompressed = 0;
}

/// 递归扫描目录下所有 JSON（跳过 author.* 与隐藏文件），解析出条目。
/// 集合名 = 相对 inputDir 的第一级目录名。
void scanCorpus(String inputDir, List<CorpusItem> out, PackStats stats) {
  final root = Directory(inputDir);
  if (!root.existsSync()) {
    throw StateError('输入目录不存在: $inputDir');
  }
  final files = <File>[];
  for (final e in root.listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final name = e.uri.pathSegments.last;
    if (name.startsWith('.') || name.startsWith('author')) continue;
    if (!name.endsWith('.json')) continue;
    files.add(e);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  for (final f in files) {
    var rel = f.path;
    if (rel.startsWith(root.path) && rel.length > root.path.length) {
      rel = rel.substring(root.path.length + 1);
    }
    final segs = rel.split('/');
    final collection = segs.length > 1 ? segs.first : '_root';
    try {
      final decoded = json.decode(f.readAsStringSync());
      final List objs = decoded is List ? decoded : [decoded];
      final fallbackTitle = f.path.split('/').last.replaceAll(RegExp(r'\.json$'), '');
      var addedInFile = 0;
      for (final o in objs) {
        if (o is! Map) continue;
        final item = _parseItem(o, collection, fallbackTitle);
        if (item == null) {
          stats.skippedEmpty++;
          continue;
        }
        out.add(item);
        addedInFile++;
      }
      if (decoded is List && objs.isEmpty) {
        stats.warnings.add('空数组文件: ${f.path}');
      }
      if (addedInFile == 0 && objs.isNotEmpty) {
        stats.warnings.add('无可识别条目: ${f.path}');
      }
    } catch (err) {
      stats.warnings.add('解析失败 ${f.path}: $err');
    }
  }
}

CorpusItem? _parseItem(Map o, String collection, String fallbackTitle) {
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
    // 容错：个别语料文件 notes 为字符串，按行拆为多条。
    notes.addAll(rawNotes.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty));
  } else if (rawNotes is List) {
    for (final n in rawNotes) {
      if (n is String && n.trim().isNotEmpty) notes.add(n.trim());
    }
  }
  return CorpusItem(collection, title, author, paragraphs, notes);
}

/// 去重并按（集合, 标题, 作者, 正文）稳定排序。
///
/// 去重键为「繁→简归一化后的 标题+作者+正文」（不含集合与注释）：
/// - 简繁体同一首诗只保留一篇（如 全唐诗/州橋 与 网络拾遗/州桥）；
/// - 同文跨集合只保留一篇（如 网络拾遗×宋诗、网络拾遗×元明清诗）；
/// - 同文不同注本只保留一篇，且优先保留带注释的版本。
List<CorpusItem> dedupAndSort(List<CorpusItem> items, PackStats stats, S2T s2t) {
  final kept = <String, CorpusItem>{};
  for (final it in items) {
    final h = md5
        .convert(utf8.encode(
            '${s2t.normalize(it.title)}\x1f${s2t.normalize(it.author)}\x1f'
            '${s2t.normalize(it.paragraphs.join('\x1e'))}'))
        .toString();
    stats.perCollection[it.collection] = (stats.perCollection[it.collection] ?? 0) + 1;
    final prev = kept[h];
    if (prev != null) {
      stats.duplicates++;
      // 已留篇无注释而新到篇有注释时，改留新到篇（注本更全）。
      if (prev.notes.isEmpty && it.notes.isNotEmpty) kept[h] = it;
      continue;
    }
    kept[h] = it;
  }
  final unique = kept.values.toList();
  for (final it in unique) {
    stats.perCollectionUnique[it.collection] =
        (stats.perCollectionUnique[it.collection] ?? 0) + 1;
  }
  unique.sort((a, b) {
    var c = a.collection.compareTo(b.collection);
    if (c != 0) return c;
    c = a.title.compareTo(b.title);
    if (c != 0) return c;
    c = a.author.compareTo(b.author);
    if (c != 0) return c;
    return a.blobText.compareTo(b.blobText);
  });
  return unique;
}

/// 由条目构建完整 pack 字节（含头部、meta、chunk 表与压缩正文）。
///
/// [encrypt] = true 时产出 GSPK v2：meta 与每个 chunk 走 native 加密
/// （AES-256-CTR + HMAC-SHA256），header 内嵌 per-pack 随机 salt。
/// [packSalt] 供测试注入固定盐；缺省随机生成。
Uint8List buildPackBytes(List<CorpusItem> items, S2T s2t,
    {int chunkSize = 256 * 1024,
    bool encrypt = true,
    Uint8List? packSalt}) {
  // 1. 集合与作者 intern。
  final collections = <String>{};
  final authors = <String>{};
  for (final it in items) {
    collections.add(it.collection);
    authors.add(it.author);
  }
  final collectionList = collections.toList()..sort();
  final collectionId = {
    for (var i = 0; i < collectionList.length; i++) collectionList[i]: i
  };
  final authorList = authors.toList()..sort();
  final authorId = {for (var i = 0; i < authorList.length; i++) authorList[i]: i};

  // 2. 标题 blob（原文）与归一化 blob（等长变换，共享 offset/len）。
  final titleBytes = BytesBuilder(copy: false);
  final normTitleBytes = BytesBuilder(copy: false);
  final titleOffs = Uint32List(items.length);
  final titleLens = Uint16List(items.length);
  for (var i = 0; i < items.length; i++) {
    final tb = utf8.encode(items[i].title);
    final nb = utf8.encode(s2t.normalize(items[i].title));
    if (tb.length != nb.length) {
      throw StateError('标题归一化后字节长度不一致: ${items[i].title}');
    }
    titleOffs[i] = titleBytes.length;
    titleLens[i] = tb.length;
    titleBytes.add(tb);
    normTitleBytes.add(nb);
  }

  // 3. 正文 blob（原文，不归一化）与 chunk 切分压缩。
  final textBytes = BytesBuilder(copy: false);
  final textOffs = Uint32List(items.length);
  final textLens = Uint32List(items.length);
  for (var i = 0; i < items.length; i++) {
    final b = utf8.encode(items[i].blobText);
    textOffs[i] = textBytes.length;
    textLens[i] = b.length;
    textBytes.add(b);
  }
  final rawText = textBytes.takeBytes();
  final chunkOffsets = <int>[];
  final chunkDatas = <Uint8List>[];
  for (var start = 0; start < rawText.length; start += chunkSize) {
    final end = start + chunkSize > rawText.length ? rawText.length : start + chunkSize;
    final compressed = Uint8List.fromList(
        ZLibCodec(level: 9, memLevel: 9).encode(rawText.sublist(start, end)));
    chunkOffsets.add(0); // 占位，写入时回填
    chunkDatas.add(compressed);
  }

  // 4. meta 块。
  final meta = ByteWriter();
  for (final c in collectionList) {
    meta.str16(c);
  }
  for (final a in authorList) {
    meta.str16(a);
  }
  final tb = titleBytes.takeBytes();
  meta.u32(tb.length);
  meta.raw(tb);
  final nb = normTitleBytes.takeBytes();
  meta.u32(nb.length);
  meta.raw(nb);
  final records = BytesBuilder(copy: true); // rec 缓冲复用，必须拷贝
  final rec = ByteData(Gspk.recordSize);
  for (var i = 0; i < items.length; i++) {
    rec.setUint8(0, collectionId[items[i].collection]!);
    rec.setUint32(1, titleOffs[i], Endian.little);
    rec.setUint16(5, titleLens[i], Endian.little);
    rec.setUint32(7, authorId[items[i].author]!, Endian.little);
    rec.setUint32(11, textOffs[i], Endian.little);
    rec.setUint32(15, textLens[i], Endian.little);
    records.add(rec.buffer.asUint8List());
  }
  meta.raw(records.takeBytes());
  final rawMeta = meta.takeBytes();
  final compressedMeta =
      Uint8List.fromList(ZLibCodec(level: 9, memLevel: 9).encode(rawMeta));

  // 5. 组装文件：header + meta + chunkTable + chunks。
  //    encrypt=true → v2（64 字节头 + 16 字节 salt，meta/chunk 加密 blob）。
  final salt = packSalt ?? _randomSalt();
  final headerSize = encrypt ? Gspk.headerSizeV2 : Gspk.headerSizeV1;
  final metaBlob = encrypt
      ? NativeCrypto.encrypt(salt, compressedMeta)
      : compressedMeta;
  final metaStart = headerSize;
  final chunkTableOffset = metaStart + metaBlob.length;
  var chunkDataOffset = chunkTableOffset + chunkOffsets.length * 8;
  final out = BytesBuilder(copy: true); // chunkHeader 复用缓冲，必须拷贝
  final head = ByteData(headerSize);
  head.setUint8(0, Gspk.magic[0]);
  head.setUint8(1, Gspk.magic[1]);
  head.setUint8(2, Gspk.magic[2]);
  head.setUint8(3, Gspk.magic[3]);
  head.setUint16(4, encrypt ? Gspk.version : 1, Endian.little);
  head.setUint16(6, encrypt ? Gspk.flagEncrypted : 0, Endian.little);
  head.setUint32(8, items.length, Endian.little);
  head.setUint32(12, collectionList.length, Endian.little);
  head.setUint32(16, authorList.length, Endian.little);
  head.setUint32(20, chunkDatas.length, Endian.little);
  head.setUint32(24, chunkSize, Endian.little);
  head.setUint32(28, rawMeta.length, Endian.little);
  head.setUint32(32, compressedMeta.length, Endian.little);
  head.setUint32(36, chunkTableOffset & 0xFFFFFFFF, Endian.little);
  head.setUint32(40, chunkTableOffset >> 32, Endian.little);
  head.setUint32(44, 0, Endian.little);
  if (encrypt) {
    head.buffer.asUint8List().setRange(
        Gspk.headerSizeV1, Gspk.headerSizeV2, salt);
  }
  out.add(head.buffer.asUint8List());
  out.add(metaBlob);
  final table = ByteData(chunkOffsets.length * 8);
  for (var i = 0; i < chunkDatas.length; i++) {
    table.setUint64(i * 8, chunkDataOffset, Endian.little);
    chunkDataOffset += 8 + (encrypt ? Gspk.blobOverhead : 0) + chunkDatas[i].length;
  }
  out.add(table.buffer.asUint8List());
  final chunkHeader = ByteData(8);
  final chunkRawLens = chunkRawLengths(rawText.length, chunkSize);
  for (var i = 0; i < chunkDatas.length; i++) {
    final blob = encrypt
        ? NativeCrypto.encrypt(salt, chunkDatas[i])
        : chunkDatas[i];
    chunkHeader.setUint32(0, blob.length, Endian.little);
    chunkHeader.setUint32(4, chunkRawLens[i], Endian.little);
    out.add(chunkHeader.buffer.asUint8List());
    out.add(blob);
  }
  return out.takeBytes();
}

/// 每 chunk 未压缩原始字节数（v2 uncompLen 字段记录实际值）。
List<int> chunkRawLengths(int rawTextLength, int chunkSize) {
  final lens = <int>[];
  for (var start = 0; start < rawTextLength; start += chunkSize) {
    final end = start + chunkSize > rawTextLength ? rawTextLength : start + chunkSize;
    lens.add(end - start);
  }
  return lens;
}

Uint8List _randomSalt() {
  final rnd = Random.secure();
  return Uint8List.fromList(List.generate(16, (_) => rnd.nextInt(256)));
}

/// 回读自校验：全文流 md5 + 随机抽样比对 + 归一化偏移比对。
/// 返回失败描述列表（空列表 = 通过）。
List<String> verifyPack(
    Uint8List pack, List<CorpusItem> items, S2T s2t,
    {int sampleCount = 1000, int? seed}) {
  final errors = <String>[];
  final parsed = _PackedData.parse(pack);
  if (parsed.itemCount != items.length) {
    errors.add('条目数不一致: pack=${parsed.itemCount} 期望=${items.length}');
    return errors;
  }
  // 全文流 md5：正文 blob 即所有 chunk 解压后的顺序拼接。
  final digest = md5.convert(_chunkStream(parsed).toList());
  final expect = md5
      .convert(utf8.encode(items.map((e) => e.blobText).join()))
      .toString();
  if (digest.toString() != expect) {
    errors.add('全文流 md5 不一致');
  }
  // 随机抽样。
  final rnd = Random(seed ?? 42);
  for (var k = 0; k < sampleCount && errors.length <= 20; k++) {
    final i = rnd.nextInt(items.length);
    final title = parsed.titleAt(i);
    final text = parsed.textAt(i);
    if (title != items[i].title) {
      errors.add('[$i] 标题不一致: "$title" != "${items[i].title}"');
    }
    if (text != items[i].blobText) {
      errors.add('[$i] 正文不一致');
    }
    // 归一化标题应精确落在同一 offset（等长变换）。
    final normBytes = utf8.encode(s2t.normalize(items[i].title));
    final off = parsed.titleOffs[i];
    if (off + normBytes.length > parsed.normTitleBlob.length) {
      errors.add(
          '[$i] 归一化偏移越界: off=$off normLen=${normBytes.length} '
          'normBlob=${parsed.normTitleBlob.length} titleLen=${parsed.titleLens[i]} '
          'title="${items[i].title}" packTitle="${parsed.titleAt(i)}"');
      continue;
    }
    final actual = Uint8List.sublistView(
        parsed.normTitleBlob, off, off + normBytes.length);
    if (!_bytesEqual(actual, normBytes)) {
      errors.add('[$i] 归一化标题比对失败');
    }
  }
  return errors;
}

bool _bytesEqual(Uint8List a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Iterable<int> _chunkStream(_PackedData p) sync* {
  for (var c = 0; c < p.chunkCount; c++) {
    yield* p.chunkRaw(c);
  }
}

/// 打包端轻量读取器（与运行时 GspkReader 解析逻辑一致，供校验/单测用）。
class _PackedData {
  _PackedData._(this.bytes, this.header, this.meta, this.collections,
      this.authors, this.titleBlob, this.normTitleBlob, this.titleOffs,
      this.titleLens, this.authorIds, this.textOffs, this.textLens,
      this.chunkSize, this.chunkTableOffset,
      {required bool encrypted, required Uint8List salt})
      : _encrypted = encrypted,
        _salt = salt;

  final Uint8List bytes;
  final Map<String, int> header;
  final Uint8List meta;
  final bool _encrypted;
  final Uint8List _salt;
  final List<String> collections;
  final List<String> authors;
  final Uint8List titleBlob;
  final Uint8List normTitleBlob;
  final Uint32List titleOffs;
  final Uint16List titleLens;
  final Uint32List authorIds;
  final Uint32List textOffs;
  final Uint32List textLens;
  final int chunkSize;
  final int chunkTableOffset;

  late final Uint64List _chunkOffsets = () {
    final bd = ByteData.sublistView(bytes, chunkTableOffset);
    final list = Uint64List(header['chunkCount']!);
    for (var i = 0; i < list.length; i++) {
      list[i] = bd.getUint64(i * 8, Endian.little);
    }
    return list;
  }();

  int get chunkCount => header['chunkCount']!;

  int get itemCount => header['itemCount']!;

  /// 解压整块原始数据（v2 先经 native 解密）。
  Uint8List chunkRaw(int chunk) {
    final off = _chunkOffsets[chunk];
    final bd = ByteData.sublistView(bytes, off);
    final len0 = bd.getUint32(0, Endian.little);
    final compressed = _encrypted
        ? NativeCrypto.decrypt(_salt,
            Uint8List.sublistView(bytes, off + 8, off + 8 + len0))
        : Uint8List.fromList(bytes.sublist(off + 8, off + 8 + len0));
    return Uint8List.fromList(ZLibCodec().decode(compressed));
  }

  static _PackedData parse(Uint8List bytes) {
    final header = Gspk.parseHeader(bytes);
    final encrypted = Gspk.isEncrypted(header);
    final salt = encrypted ? Gspk.packSalt(bytes) : Uint8List(0);
    final metaComp = header['metaCompressed']!;
    final headerLen = Gspk.headerSizeFor(header['version']!);
    final compressedMeta = encrypted
        ? NativeCrypto.decrypt(salt,
            Uint8List.sublistView(bytes, headerLen, headerLen + metaComp + Gspk.blobOverhead))
        : Uint8List.fromList(bytes.sublist(headerLen, headerLen + metaComp));
    final metaRaw =
        Uint8List.fromList(ZLibCodec().decode(compressedMeta));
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
    final titleBlob = Uint8List.sublistView(metaRaw, p, p + titleLen);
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
    return _PackedData._(bytes, header, metaRaw, collections, authors, titleBlob,
        normBlob, titleOffs, titleLens, authorIds, textOffs, textLens,
        header['chunkSize']!, Gspk.chunkTableOffset(header),
        encrypted: encrypted, salt: salt);
  }

  String titleAt(int i) =>
      utf8.decode(titleBlob.sublist(titleOffs[i], titleOffs[i] + titleLens[i]));

  String textAt(int i) {
    final start = textOffs[i];
    final end = start + textLens[i];
    final size = chunkSize;
    final firstChunk = start ~/ size;
    final lastChunk = (end - 1) ~/ size;
    if (firstChunk == lastChunk) {
      return utf8.decode(_chunkRange(firstChunk, start, end));
    }
    final buf = BytesBuilder(copy: false);
    for (var c = firstChunk; c <= lastChunk; c++) {
      final cStart = c * size;
      final from = start > cStart ? start - cStart : 0;
      final cEnd = (c + 1) * size;
      final to = end < cEnd ? end - cStart : cEnd - cStart;
      buf.add(_chunkRange(c, cStart + from, cStart + to));
    }
    return utf8.decode(buf.takeBytes());
  }

  Uint8List _chunkRange(int chunk, int from, int to) {
    final raw = chunkRaw(chunk);
    return Uint8List.sublistView(raw, from - chunk * chunkSize, to - chunk * chunkSize);
  }
}
