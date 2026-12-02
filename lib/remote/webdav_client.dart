/// 极简 WebDAV 客户端：PUT / GET / MKCOL / PROPFIND + Basic 认证。
///
/// 只覆盖"建目录 → 上传 → 下载 → 存在性检查"这条备份链路，
/// 兼容坚果云（dav.jianguoyun.com）等常见网盘，不追求完整协议实现。
///
/// 本文件属服务器交互代码，开源时随 lib/remote/ 一并忽略。
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'tls_fallback.dart';

class WebDavException implements Exception {
  const WebDavException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class WebDavClient {
  WebDavClient({
    required String baseUrl,
    required this.username,
    required this.password,
    http.Client? httpClient,
  })  : baseUrl = _normalizeBase(baseUrl),
        _externalClient = httpClient;

  final String baseUrl; // 形如 https://dav.jianguoyun.com/dav
  final String username;
  final String password;

  String get _auth =>
      'Basic ${base64Encode(utf8.encode('$username:$password'))}';

  /// 规整 base：去尾斜杠与空白；必须是 https（备份内容不允许明文 http）。
  static String _normalizeBase(String url) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (!u.startsWith('https://')) {
      throw const WebDavException('WebDAV 地址必须以 https:// 开头');
    }
    if (u.length <= 'https://'.length) {
      throw const WebDavException('WebDAV 地址不完整');
    }
    return u;
  }

  /// 规整相对路径：去首尾斜杠、拒绝 .. 与空白段。
  static String normalizePath(String path) {
    final segments = <String>[];
    for (final seg in path.split('/')) {
      final s = seg.trim();
      if (s.isEmpty || s == '.') continue;
      if (s == '..') throw const WebDavException('路径不合法');
      segments.add(s);
    }
    return segments.join('/');
  }

  Uri _uri(String path) {
    final p = normalizePath(path);
    return Uri.parse(p.isEmpty ? '$baseUrl/' : '$baseUrl/$p');
  }

  final http.Client? _externalClient; // 单测注入 MockClient 用

  http.Client? _ownClient;

  http.Client get _client {
    final external = _externalClient;
    if (external != null) return external;
    return _ownClient ??= http.Client();
  }

  /// 执行请求；遇证书校验失败（典型为 WiFi/运营商 DNS 劫持，见 tls_fallback.dart）
  /// 时，改用 DoH 直连真实 IP 重试一次。op 内部每次调用都要新建请求对象。
  Future<T> _run<T>(Future<T> Function(http.Client client) op) async {
    try {
      return await op(_client);
    } on HandshakeException catch (e) {
      if (!isCertVerifyFailure(e)) rethrow;
      final pinned = await resolvePinnedClient(Uri.parse(baseUrl).host);
      if (pinned == null) rethrow;
      return op(pinned);
    }
  }

  /// 逐级创建目录（已存在则跳过）。
  Future<void> mkdirp(String dirPath) async {
    final segments = normalizePath(dirPath).split('/')
      ..removeWhere((s) => s.isEmpty);
    var current = '';
    for (final seg in segments) {
      current = '$current/$seg';
      final resp = await _run((client) async {
        final r = await client.send(http.Request('MKCOL', _uri(current))
          ..headers['Authorization'] = _auth);
        await r.stream.drain<void>();
        return r;
      });
      // 201 创建 / 405 已存在 / 301 服务端重定向归一，均视为成功
      if (resp.statusCode == 201 || resp.statusCode == 405) continue;
      if (resp.statusCode == 404 || resp.statusCode == 409) {
        // 父级缺失：服务端不支持多级 MKCOL，但逐级创建不应再出现；报错终止
        throw WebDavException('无法创建目录 $current（${resp.statusCode}）',
            statusCode: resp.statusCode);
      }
      if (resp.statusCode == 401) {
        throw const WebDavException('账号或密码不正确（401）', statusCode: 401);
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) continue;
      // 403 等其它状态：目录可能已存在（部分服务端），用 PROPFIND 复核
      if (!await exists(current)) {
        throw WebDavException('无法创建目录 $current（${resp.statusCode}）',
            statusCode: resp.statusCode);
      }
    }
  }

  /// 文件是否存在（PROPFIND Depth:0；207 存在 / 404 不存在）。
  Future<bool> exists(String path) async {
    final resp = await _run((client) async {
      final r = await client.send(http.Request(
              'PROPFIND', _uri(normalizePath(path)))
        ..headers['Authorization'] = _auth
        ..headers['Depth'] = '0');
      await r.stream.drain<void>();
      return r;
    });
    if (resp.statusCode == 207) return true;
    if (resp.statusCode == 404) return false;
    if (resp.statusCode == 401) {
      throw const WebDavException('账号或密码不正确（401）', statusCode: 401);
    }
    throw WebDavException('云端访问失败（${resp.statusCode}）',
        statusCode: resp.statusCode);
  }

  /// 上传文本（自动建父目录）。
  Future<void> putString(String path, String content) async {
    final normalized = normalizePath(path);
    final dir = normalized.contains('/')
        ? normalized.substring(0, normalized.lastIndexOf('/'))
        : '';
    if (dir.isNotEmpty) await mkdirp(dir);
    final resp = await _run((client) => client.put(
          _uri(normalized),
          headers: {
            'Authorization': _auth,
            'Content-Type': 'application/octet-stream',
          },
          body: utf8.encode(content),
        ));
    if (resp.statusCode == 401) {
      throw const WebDavException('账号或密码不正确（401）', statusCode: 401);
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw WebDavException('上传失败（${resp.statusCode}）',
          statusCode: resp.statusCode);
    }
  }

  /// 下载文本；不存在时抛 WebDavException('云端没有备份文件')。
  Future<String> getString(String path) async {
    final resp = await _run((client) => client.get(
          _uri(normalizePath(path)),
          headers: {'Authorization': _auth},
        ));
    if (resp.statusCode == 404) {
      throw const WebDavException('云端没有备份文件', statusCode: 404);
    }
    if (resp.statusCode == 401) {
      throw const WebDavException('账号或密码不正确（401）', statusCode: 401);
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw WebDavException('下载失败（${resp.statusCode}）',
          statusCode: resp.statusCode);
    }
    return utf8.decode(resp.bodyBytes);
  }

  /// 释放底层连接（页面操作完成后调用可选）。
  void close() {
    _ownClient?.close();
    _ownClient = null;
  }
}
