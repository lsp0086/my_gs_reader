/// 服务器账号（Cloudflare Worker + D1）与收藏同步客户端。
///
/// 接口约定见 cloudflare/README.md；token（HS256 JWT，30 天）与登录邮箱
/// 持久化在 SharedPreferences。服务器只存/取作品名与作者。
///
/// 本文件属服务器交互代码，开源时随 lib/remote/ 一并忽略。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'server_config.dart';
import 'tls_fallback.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// 服务器侧收藏条目（只含作品名与作者）。
class RemoteFavorite {
  RemoteFavorite(this.title, this.author);

  final String title;
  final String author;

  Map<String, dynamic> toJson() => {'title': title, 'author': author};
}

class AccountApi extends ChangeNotifier {
  AccountApi(this._prefs);

  static const _kEmail = 'remote_email';
  static const _kToken = 'remote_token';

  static const _timeout = Duration(seconds: 15);

  /// 服务端地址编译期内置：远程备份属私有代码，不开放用户自定义（防滥用/钓鱼），
  /// 只保留登录/注册交互。更换服务器时改这一处即可。
  static const String baseUrl = kServerBaseUrl;

  final SharedPreferences _prefs;

  String get email => _prefs.getString(_kEmail) ?? '';
  String get token => _prefs.getString(_kToken) ?? '';
  bool get loggedIn => token.isNotEmpty && email.isNotEmpty;

  Future<void> _saveSession(String email, String token) async {
    await _prefs.setString(_kEmail, email);
    await _prefs.setString(_kToken, token);
    notifyListeners();
  }

  Future<void> logout() async {
    await _prefs.remove(_kToken);
    notifyListeners();
  }

  /* ******************************** 账号 ******************************** */

  /// 注册。返回 true 表示需要邮箱验证码（随后调 verify）。
  Future<bool> register(String email, String password) async {
    final data = await _send('POST', 'api/register', auth: false, body: {
      'email': email.trim().toLowerCase(),
      'password': password,
    });
    await _prefs.setString(_kEmail, email.trim().toLowerCase());
    return data['needVerify'] == true;
  }

  /// 提交 6 位验证码完成邮箱验证。
  Future<void> verify(String code) => _send('POST', 'api/verify',
      auth: false, body: {'email': email, 'code': code.trim()});

  /// 登录并保存 token。
  Future<void> login(String email, String password) async {
    final data = await _send('POST', 'api/login', auth: false, body: {
      'email': email.trim().toLowerCase(),
      'password': password,
    });
    final token = data['token'];
    final savedEmail = data['email'];
    if (token is! String || token.isEmpty || savedEmail is! String) {
      throw const ApiException('服务器响应异常');
    }
    await _saveSession(savedEmail, token);
  }

  /// 修改密码（需已登录；服务端校验当前密码）。
  Future<void> changePassword(String oldPassword, String newPassword) async {
    await _send('POST', 'api/password', body: {
      'oldPassword': oldPassword,
      'newPassword': newPassword,
    });
  }

  /// 校验已存 token；失效（401）时静默登出并返回 false。
  Future<bool> checkSession() async {
    if (!loggedIn) return false;
    try {
      await _send('GET', 'api/me');
      return true;
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        await logout();
        return false;
      }
      rethrow;
    }
  }

  /* ******************************** 收藏 ******************************** */

  /// 拉取云端收藏条目。
  Future<List<RemoteFavorite>> pullFavorites() async {
    final data = await _send('GET', 'api/favorites');
    final list = data['items'];
    if (list is! List) throw const ApiException('服务器响应异常');
    return [
      for (final e in list)
        if (e is Map && e['title'] is String)
          RemoteFavorite(e['title'] as String,
              e['author'] is String ? e['author'] as String : ''),
    ];
  }

  /// 上传收藏条目，返回云端总数。replace=true 先清空云端再传。
  Future<int> pushFavorites(List<RemoteFavorite> items,
      {bool replace = false}) async {
    final data = await _send('PUT', 'api/favorites', body: {
      'mode': replace ? 'replace' : 'merge',
      'items': [for (final it in items) it.toJson()],
    });
    return (data['total'] as num?)?.toInt() ?? 0;
  }

  /* ******************************** 底座 ******************************** */

  Uri _uri(String path) => Uri.parse('$baseUrl/$path');

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (auth && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
    final payload = utf8.encode(jsonEncode(body ?? {}));
    late http.Response resp;
    try {
      resp = await _request(method, _uri(path), headers, payload);
    } on TimeoutException {
      throw const ApiException('连接超时，请稍后再试');
    } on SocketException {
      throw const ApiException('无法连接服务器，请检查地址与网络');
    } on http.ClientException {
      throw const ApiException('网络请求失败，请稍后再试');
    } on HandshakeException {
      // 证书校验失败且 DoH 直连重试也无效（中间人代理/自签证书）
      throw const ApiException(kTlsVerifyFailedHint);
    }

    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      data = decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      data = {};
    }
    if (resp.statusCode >= 400) {
      final msg = data['error'];
      throw ApiException(
        msg is String && msg.isNotEmpty ? msg : '请求失败（${resp.statusCode}）',
        statusCode: resp.statusCode,
      );
    }
    return data;
  }

  /// 发请求；证书校验失败（DNS 劫持，见 tls_fallback.dart）时
  /// 改用 DoH 直连真实 IP 重试一次。
  Future<http.Response> _request(
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int> payload,
  ) async {
    try {
      final client = http.Client();
      try {
        return await _doSend(client, method, uri, headers, payload);
      } finally {
        client.close();
      }
    } on HandshakeException catch (e) {
      if (!isCertVerifyFailure(e)) rethrow;
      final pinned = await resolvePinnedClient(uri.host);
      if (pinned == null) rethrow;
      return _doSend(pinned, method, uri, headers, payload);
    }
  }

  Future<http.Response> _doSend(
    http.Client client,
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int> payload,
  ) async {
    switch (method) {
      case 'GET':
        return client.get(uri, headers: headers).timeout(_timeout);
      case 'POST':
        return client.post(uri, headers: headers, body: payload).timeout(_timeout);
      case 'PUT':
        return client.put(uri, headers: headers, body: payload).timeout(_timeout);
      default:
        throw StateError('不支持的方法: $method');
    }
  }
}
