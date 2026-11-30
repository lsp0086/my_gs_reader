/// GSPK 二进制格式定义（packer 与运行时 reader 共用）。
///
/// v1（未加密，48 字节头）：
/// ```
/// [Header 48 字节]
///   0   magic "GSPK"
///   4   version      u16 = 1
///   6   flags        u16 = 0
///   8   itemCount    u32
///   12  collectionCount u32
///   16  authorCount  u32
///   20  chunkCount   u32
///   24  chunkSize    u32   （每块未压缩字节数）
///   28  metaUncompressed u32
///   32  metaCompressed   u32
///   36  chunkTableOffset u64 （chunk 偏移表的绝对文件偏移）
///   44  reserved     u32
/// [meta zlib 块 metaCompressed 字节]
/// [chunk 偏移表 chunkCount × u64 绝对文件偏移]
/// [chunks...] 每块: [compressedLen u32][uncompressedLen u32][zlib 数据]
/// ```
///
/// v2（加密，64 字节头）：
/// ```
/// [Header 64 字节] 与 v1 相同字段 +：
///   48  packSalt   16 字节（per-pack 随机盐，进 native 密钥派生）
/// [meta blob]  = [nonce 12][AES-CTR(zlib meta)][tag 16]，长度 = metaCompressed + 28
/// [chunk 偏移表]
/// [chunks...] 每块: [blobLen u32 = zlibCompLen + 28][uncompressedLen u32]
///                   [nonce 12][AES-CTR(zlib 数据)][tag 16]
/// ```
///
/// meta 未压缩布局：
/// ```
/// collection 名称: collectionCount × (u16 len + utf8)
/// author 名称:     authorCount       × (u16 len + utf8)
/// titleBlob:       u32 字节长 + utf8 字节（所有标题按 item 顺序拼接）
/// records:         itemCount × 19 字节:
///   collId u8 | titleOff u32 | titleLen u16 | authorId u32 | textOff u32 | textLen u32
/// ```
/// titleOff 对 titleBlob（原文）与归一化标题 blob（等长变换）通用。
/// 正文 blob 中每篇为 paragraphs 以 '\n' 连接；若有注释，追加 '\x01' + 注释行。
library;

import 'dart:convert';
import 'dart:typed_data';

class Gspk {
  static const List<int> magic = [0x47, 0x53, 0x50, 0x4B]; // "GSPK"
  static const int version = 2;
  static const int headerSizeV1 = 48;
  static const int headerSizeV2 = 64;

  /// 当前写入端 header 尺寸（v2）。
  static const int headerSize = headerSizeV2;
  static const int recordSize = 19;
  static const int notesSentinel = 0x01;

  /// flags：bit0 = meta/chunk 已加密（v2）。
  static const int flagEncrypted = 0x0001;

  /// 每 blob 加密封装开销：nonce 12 + tag 16。
  static const int blobOverhead = 28;

  static int headerSizeFor(int version) =>
      version >= 2 ? headerSizeV2 : headerSizeV1;

  /// 从 header 提取关键字段。
  static Map<String, int> parseHeader(Uint8List bytes) {
    if (bytes.length < headerSizeV1) {
      throw const FormatException('GSPK: 文件过小');
    }
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != magic[i]) throw const FormatException('GSPK: magic 不匹配');
    }
    final bd = ByteData.sublistView(bytes);
    final version = bd.getUint16(4, Endian.little);
    if (version > Gspk.version) {
      throw FormatException('GSPK: 版本 $version 高于支持版本 ${Gspk.version}');
    }
    return {
      'version': version,
      'flags': bd.getUint16(6, Endian.little),
      'itemCount': bd.getUint32(8, Endian.little),
      'collectionCount': bd.getUint32(12, Endian.little),
      'authorCount': bd.getUint32(16, Endian.little),
      'chunkCount': bd.getUint32(20, Endian.little),
      'chunkSize': bd.getUint32(24, Endian.little),
      'metaUncompressed': bd.getUint32(28, Endian.little),
      'metaCompressed': bd.getUint32(32, Endian.little),
      'chunkTableOffsetLo': bd.getUint32(36, Endian.little),
      'chunkTableOffsetHi': bd.getUint32(40, Endian.little),
    };
  }

  static int chunkTableOffset(Map<String, int> header) {
    return (header['chunkTableOffsetHi']! << 32) | header['chunkTableOffsetLo']!;
  }

  /// v2 头中的 per-pack salt（加密包专用）。
  static Uint8List packSalt(Uint8List bytes) {
    if (bytes.length < headerSizeV2) {
      throw const FormatException('GSPK: v2 文件过小');
    }
    return Uint8List.sublistView(bytes, headerSizeV1, headerSizeV2);
  }

  static bool isEncrypted(Map<String, int> header) =>
      (header['flags']! & flagEncrypted) != 0;
}

/// 小端写入辅助。
class ByteWriter {
  /// copy:true —— scratch 缓冲区复用写入小整数字段时必须拷贝，否则别名污染。
  final BytesBuilder _builder = BytesBuilder(copy: true);
  final ByteData _scratch = ByteData(8);

  Uint8List takeBytes() => _builder.takeBytes();

  void u8(int v) => _builder.addByte(v & 0xFF);

  void u16(int v) {
    _scratch.setUint16(0, v, Endian.little);
    _builder.add(_scratch.buffer.asUint8List(0, 2));
  }

  void u32(int v) {
    _scratch.setUint32(0, v, Endian.little);
    _builder.add(_scratch.buffer.asUint8List(0, 4));
  }

  void u64(int v) {
    _scratch.setUint64(0, v, Endian.little);
    _builder.add(_scratch.buffer.asUint8List(0, 8));
  }

  void raw(List<int> data) => _builder.add(data);

  /// u16 长度前缀 + utf8 字节。
  void str16(String s) {
    final b = utf8.encode(s);
    if (b.length > 0xFFFF) throw StateError('字符串超长: ${s.length}');
    u16(b.length);
    raw(b);
  }
}
