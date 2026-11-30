/// lib/remote/ 单测：口令加密往返、WebDAV 客户端（MockClient）、服务端地址内置校验。
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gs_reader/remote/account_api.dart';
import 'package:gs_reader/remote/backup_crypto.dart';
import 'package:gs_reader/remote/server_config.dart';
import 'package:gs_reader/remote/webdav_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('BackupCrypto', () {
    test('加解密往返', () async {
      const plain = '{"type":"gs_reader_favorites","favorites":[{"title":"静夜思"}]}';
      final payload = await BackupCrypto.encryptString('口令abc123', plain);
      expect(payload, isNot(contains('静夜思'))); // 不含明文
      final map = jsonDecode(payload) as Map<String, dynamic>;
      expect(map['magic'], BackupCrypto.magicKey);
      expect(map['iter'], BackupCrypto.kdfIterations);
      final back = await BackupCrypto.decryptString('口令abc123', payload);
      expect(back, plain);
    });

    test('错误口令抛 FormatException', () async {
      final payload =
          await BackupCrypto.encryptString('right-pass', 'hello 古诗');
      await expectLater(
        BackupCrypto.decryptString('wrong-pass', payload),
        throwsFormatException,
      );
    });

    test('密文篡改被验签拦截', () async {
      final payload = await BackupCrypto.encryptString('pw', 'data');
      final map = jsonDecode(payload) as Map<String, dynamic>;
      final ct = base64Decode(map['ct'] as String);
      ct[0] ^= 0x01;
      map['ct'] = base64Encode(ct);
      await expectLater(
        BackupCrypto.decryptString('pw', jsonEncode(map)),
        throwsFormatException,
      );
    });

    test('非本格式 payload 拒绝', () async {
      await expectLater(
        BackupCrypto.decryptString('pw', '{"foo":1}'),
        throwsFormatException,
      );
    });
  });

  group('WebDavClient', () {
    test('normalizePath', () {
      expect(WebDavClient.normalizePath('/gs_reader/backup.json'),
          'gs_reader/backup.json');
      expect(WebDavClient.normalizePath('a//b/./'), 'a/b');
      expect(() => WebDavClient.normalizePath('a/../b'), throwsA(anything));
    });

    test('非 https 拒绝', () {
      expect(
        () => WebDavClient(
            baseUrl: 'http://dav.example.com', username: 'u', password: 'p'),
        throwsA(anything),
      );
    });

    test('putString：逐级建目录 + Basic 认证 + 内容原样上传', () async {
      final requests = <http.Request>[];
      final client = WebDavClient(
        baseUrl: 'https://dav.example.com/dav/',
        username: 'user',
        password: 'pass',
        httpClient: MockClient((req) async {
          requests.add(req);
          return http.Response('', req.method == 'PUT' ? 201 : 201);
        }),
      );
      await client.putString('gs_reader/backup.json', '{"a":1}');
      expect(requests.map((r) => r.method), ['MKCOL', 'PUT']);
      expect(requests[0].url, Uri.parse('https://dav.example.com/dav/gs_reader'));
      expect(requests[1].url,
          Uri.parse('https://dav.example.com/dav/gs_reader/backup.json'));
      expect(requests[1].headers['authorization'], startsWith('Basic '));
      expect(utf8.decode(requests[1].bodyBytes), '{"a":1}');
    });

    test('getString：404 报"云端没有备份文件"', () async {
      final client = WebDavClient(
        baseUrl: 'https://dav.example.com/dav',
        username: 'u',
        password: 'p',
        httpClient: MockClient((req) async => http.Response('', 404)),
      );
      await expectLater(
        client.getString('gs_reader/backup.json'),
        throwsA(isA<WebDavException>()
            .having((e) => e.message, 'message', '云端没有备份文件')),
      );
    });

    test('exists：207 存在 / 404 不存在', () async {
      var code = 207;
      final client = WebDavClient(
        baseUrl: 'https://dav.example.com/dav',
        username: 'u',
        password: 'p',
        httpClient: MockClient((req) async => http.Response('', code)),
      );
      expect(await client.exists('gs_reader/favorites_backup.json'), isTrue);
      code = 404;
      expect(await client.exists('gs_reader/favorites_backup.json'), isFalse);
    });
  });

  group('AccountApi', () {
    test('服务端地址编译期内置（用户不可配置）', () {
      expect(AccountApi.baseUrl, kServerBaseUrl);
      expect(kServerBaseUrl.startsWith('https://'), isTrue);
    });

    test('RemoteFavorite json', () {
      final f = RemoteFavorite('静夜思', '李白');
      expect(f.toJson(), {'title': '静夜思', 'author': '李白'});
    });
  });
}
