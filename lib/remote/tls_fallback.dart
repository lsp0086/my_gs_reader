/// TLS 证书校验失败兜底（DNS 劫持场景）。
///
/// 现象：公共 WiFi / 部分运营商网络会劫持本机 DNS，域名被解析到劫持方 IP，
/// 其证书无法通过校验，表现为 HandshakeException(CERTIFICATE_VERIFY_FAILED)，
/// 换蜂窝网络即恢复。此处在请求失败时改用 DoH（阿里 223.5.5.5 / 腾讯
/// 120.53.53.53，均为 IP 直连、证书内置 IP SAN，不依赖本机 DNS）拿到真实 IP，
/// 再直连该 IP 并按原域名完成 SNI 与证书校验，绕过被污染的本机 DNS。
///
/// 局限：仅修复 DNS 劫持。若网络对 TLS 做中间人代理（抓包/防火墙），
/// 证书依旧无法通过，上层用 [kTlsVerifyFailedHint] 提示用户更换网络。
///
/// 本文件属服务器交互代码，开源时随 lib/remote/ 一并忽略。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// 证书校验失败且重试无效时的用户提示。
const String kTlsVerifyFailedHint =
    '证书校验失败，当前网络可能劫持了连接（公共 WiFi 常见），请换一个网络或使用流量重试';

/// DoH 结果缓存：host → (IP 列表, 取得时间)。
final Map<String, (List<String>, DateTime)> _dohCache = {};

/// 直连客户端缓存：host → (签名=IP 列表, client)。IP 变化时重建。
final Map<String, (String, http.Client)> _pinnedClients = {};

const Duration _dohTtl = Duration(minutes: 10);

/// 是否为证书校验失败（DNS 劫持 / 自签证书的典型表现）。
bool isCertVerifyFailure(Object e) {
  if (e is! HandshakeException) return false;
  final msg = '${e.message} ${e.osError?.message ?? ''}';
  return msg.contains('CERTIFICATE_VERIFY_FAILED');
}

/// 证书校验失败后，返回按 DoH 真实 IP 直连的客户端（同 IP 复用缓存）。
/// DoH 解析失败（网络整体不可用 / TLS 中间人代理）时返回 null。
Future<http.Client?> resolvePinnedClient(String host) async {
  final ips = await _resolveIpsViaDoh(host);
  if (ips.isEmpty) return null;
  final signature = ips.join(',');
  final entry = _pinnedClients[host];
  if (entry != null && entry.$1 == signature) return entry.$2;
  entry?.$2.close();
  final client = _buildPinnedClient(ips);
  _pinnedClients[host] = (signature, client);
  return client;
}

/// 构造"TCP 连 IP、TLS 按原域名校验"的客户端。
http.Client _buildPinnedClient(List<String> ips) {
  final inner = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) async {
      final port =
          uri.port != 0 ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      Future<Socket> connect() async {
        Object? lastError;
        for (final ip in ips) {
          try {
            final socket = await Socket.connect(InternetAddress(ip), port,
                timeout: const Duration(seconds: 8));
            if (uri.scheme == 'https') {
              return await SecureSocket.secure(socket, host: uri.host);
            }
            return socket;
          } catch (e) {
            lastError = e; // 换下一个 IP
          }
        }
        throw lastError ?? const SocketException('DoH 解析的地址均无法连接');
      }

      return ConnectionTask.fromSocket(connect(), () {});
    };
  return IOClient(inner);
}

/// 用阿里 / 腾讯公共 DoH 解析 A 记录（IP 直连，不经过本机 DNS），失败返回空。
Future<List<String>> _resolveIpsViaDoh(String host) async {
  final cached = _dohCache[host];
  if (cached != null &&
      DateTime.now().difference(cached.$2) < _dohTtl) {
    return cached.$1;
  }
  for (final base in const [
    'https://223.5.5.5/resolve',
    'https://120.53.53.53/dns-query',
  ]) {
    try {
      final resp = await http
          .get(
            Uri.parse('$base?name=$host&type=A'),
            headers: const {'accept': 'application/dns-json'},
          )
          .timeout(const Duration(seconds: 6));
      final data = jsonDecode(utf8.decode(resp.bodyBytes));
      final answers = data is Map<String, dynamic> ? data['Answer'] : null;
      if (answers is! List) continue;
      final ips = [
        for (final a in answers)
          if (a is Map &&
              a['type'] == 1 &&
              a['data'] is String &&
              InternetAddress.tryParse(a['data'] as String)?.type ==
                  InternetAddressType.IPv4)
            a['data'] as String,
      ];
      if (ips.isNotEmpty) {
        _dohCache[host] = (ips, DateTime.now());
        return ips;
      }
    } catch (_) {
      // 换下一个 DoH 端点
    }
  }
  return const [];
}
