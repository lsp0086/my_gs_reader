/// 远程备份口令加密：PBKDF2-HMAC-SHA256 派生密钥 + AES-256-GCM 认证加密。
///
/// 用于 WebDAV 通道：备份 JSON 以口令加密后再上传，网盘服务商不可读。
/// 输出为平台无关的 JSON（base64 字段）；口令只在内存中出现，不落盘。
/// 重计算放独立 isolate，避免 15 万次 PBKDF2 卡 UI。
///
/// 本文件属加密与交互代码，开源时随 lib/remote/ 一并忽略。
library;

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class BackupCrypto {
  BackupCrypto._();

  static const int kdfIterations = 150000;

  static const String magicKey = 'gs_reader_enc_backup';

  /// 加密文本，返回 JSON：{v,magic,kdf,iter,salt,nonce,ct,tag}（均 base64）。
  static Future<String> encryptString(String passphrase, String plain) =>
      Isolate.run(() => _encrypt(passphrase, plain));

  /// 解密；口令错误或密文损坏抛 FormatException('口令错误或备份已损坏')。
  static Future<String> decryptString(String passphrase, String payload) =>
      Isolate.run(() => _decrypt(passphrase, payload));

  static Future<String> _encrypt(String passphrase, String plain) async {
    final salt = _random(16);
    final key = await _deriveKey(passphrase, salt);
    final aes = AesGcm.with256bits();
    final box = await aes.encrypt(utf8.encode(plain), secretKey: key);
    return jsonEncode({
      'v': 1,
      'magic': magicKey,
      'kdf': 'pbkdf2-hmac-sha256',
      'iter': kdfIterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'ct': base64Encode(box.cipherText),
      'tag': base64Encode(box.mac.bytes),
    });
  }

  static Future<String> _decrypt(String passphrase, String payload) async {
    final Object? map;
    try {
      map = jsonDecode(payload);
    } catch (_) {
      throw const FormatException('不是有效的加密备份');
    }
    if (map is! Map<String, dynamic> ||
        map['magic'] != magicKey ||
        map['salt'] is! String ||
        map['nonce'] is! String ||
        map['ct'] is! String ||
        map['tag'] is! String) {
      throw const FormatException('不是有效的加密备份');
    }
    final salt = base64Decode(map['salt'] as String);
    final key = await _deriveKey(passphrase, salt);
    final aes = AesGcm.with256bits();
    final box = SecretBox(
      base64Decode(map['ct'] as String),
      nonce: base64Decode(map['nonce'] as String),
      mac: Mac(base64Decode(map['tag'] as String)),
    );
    final List<int> plain;
    try {
      plain = await aes.decrypt(box, secretKey: key);
    } catch (_) {
      throw const FormatException('口令错误或备份已损坏');
    }
    return utf8.decode(plain);
  }

  static Future<SecretKey> _deriveKey(String passphrase, Uint8List salt) {
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: kdfIterations,
      bits: 256,
    );
    return kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
  }

  static Uint8List _random(int len) {
    final r = Uint8List(len);
    final random = Random.secure();
    for (var i = 0; i < len; i++) {
      r[i] = random.nextInt(256);
    }
    return r;
  }
}
