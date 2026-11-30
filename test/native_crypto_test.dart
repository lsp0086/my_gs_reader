/// native 加密层单测：向量自检、加解密往返、篡改检测、v1/v2 包共存。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gs_reader/data/gspk_format.dart';
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/native_crypto.dart';
import 'package:gs_reader/data/s2t.dart';

import '../tool/poetry_pack/packer_core.dart';

void main() {
  final salt = Uint8List.fromList(
      List.generate(16, (i) => (i * 17 + 3) & 0xFF));
  final plain = Uint8List.fromList(
      utf8.encode('春眠不覺曉，處處聞啼鳥。夜來風雨聲，花落知多少。'));

  test('NIST/RFC 向量自检', () {
    expect(NativeCrypto.selfTest(), isTrue);
  });

  test('加解密往返：明文还原一致，blob 长度 = 明文 + 28', () {
    final blob = NativeCrypto.encrypt(salt, plain);
    expect(blob.length, plain.length + Gspk.blobOverhead);
    final back = NativeCrypto.decrypt(salt, blob);
    expect(back, plain);
  });

  test('随机性：同一明文两次加密密文不同（随机 nonce）', () {
    final a = NativeCrypto.encrypt(salt, plain);
    final b = NativeCrypto.encrypt(salt, plain);
    expect(a, isNot(equals(b)));
  });

  test('篡改检测：密文或 tag 翻转任一字节 → 解密失败', () {
    final blob = NativeCrypto.encrypt(salt, plain);
    final bad1 = Uint8List.fromList(blob)..[20] ^= 0x01; // 密文区
    expect(() => NativeCrypto.decrypt(salt, bad1), throwsFormatException);
    final bad2 = Uint8List.fromList(blob)..[blob.length - 1] ^= 0x80; // tag 区
    expect(() => NativeCrypto.decrypt(salt, bad2), throwsFormatException);
  });

  test('盐不匹配 → 解密失败', () {
    final blob = NativeCrypto.encrypt(salt, plain);
    final otherSalt = Uint8List.fromList(List.filled(16, 0xAB));
    expect(() => NativeCrypto.decrypt(otherSalt, blob), throwsFormatException);
  });

  test('v1（未加密）与 v2（加密）包均可被 reader 读取', () async {
    final s2t = S2T.fromMapText('陣阵\n圖图\n');
    final items = [
      CorpusItem('全唐诗', '春曉', '孟浩然', ['春眠不覺曉，處處聞啼鳥。']),
      CorpusItem('全唐诗', '静夜思', '李白', ['床前明月光，疑是地上霜。']),
    ];
    for (final encrypt in [false, true]) {
      final pack = buildPackBytes(items, s2t, chunkSize: 256, encrypt: encrypt);
      final header = Gspk.parseHeader(pack);
      expect(Gspk.isEncrypted(header), encrypt, reason: 'encrypt=$encrypt');
      expect(header['version'], encrypt ? 2 : 1);
      final reader = await GspkReader.loadFromBytes(pack, s2t: s2t);
      expect(reader.itemCount, 2);
      expect(reader.readPoem(0).paragraphs.first, '春眠不覺曉，處處聞啼鳥。');
      expect(reader.readPoem(1).paragraphs.first, '床前明月光，疑是地上霜。');
    }
  });
}
