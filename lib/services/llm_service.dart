/// LLM 诗词解析服务：OpenAI 兼容 /chat/completions，非流式。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/services/llm_cache.dart';
import 'package:gs_reader/services/settings_store.dart';

class LlmException implements Exception {
  LlmException(this.message);
  final String message;
  @override
  String toString() => message;
}

class LlmService {
  LlmService(this._settings, this._cache);

  final SettingsStore _settings;
  final LlmCache _cache;

  static const _systemPrompt =
      '你是一位古典文学学者。用户会给出诗词原文，请按以下三段输出，使用简体中文，'
      '风格平实准确，不要使用 Markdown 标记符号：\n'
      '【注释】解释疑难字词与典故；\n'
      '【翻译】逐句白话翻译；\n'
      '【赏析】简要点评意境与艺术手法。';

  /// 返回解析结果文本；配置缺失或请求失败抛 LlmException。
  /// 命中缓存直接返回，成功后写入缓存（失败不写入，重试仍会请求）。
  Future<String> explainPoem(Poem poem) async {
    final cacheKey = LlmCache.keyOf(_settings, poem);
    final cached = _cache.lookup(cacheKey);
    if (cached != null) return cached;
    if (!_settings.apiConfigured) {
      throw LlmException('尚未配置 API，请到「设置 → API 接入」填写');
    }
    final url = _settings.completionsUrl;
    if (url.isEmpty) throw LlmException('API 地址为空');
    final userText = [
      '标题：${poem.title}',
      if (poem.author.isNotEmpty) '作者：${poem.author}',
      '原文：',
      ...poem.paragraphs,
    ].join('\n');

    http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(url),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${_settings.apiKey}',
            },
            body: json.encode({
              'model': _settings.apiModel,
              'temperature': 0.7,
              'messages': [
                {'role': 'system', 'content': _systemPrompt},
                {'role': 'user', 'content': userText},
              ],
            }),
          )
          .timeout(const Duration(seconds: 60));
    } catch (e) {
      throw LlmException('网络请求失败：$e');
    }
    if (response.statusCode != 200) {
      var detail = response.body;
      try {
        final j = json.decode(utf8.decode(response.bodyBytes));
        detail = j['error']?['message'] ?? detail;
      } catch (_) {}
      if (detail.length > 200) detail = detail.substring(0, 200);
      throw LlmException('接口返回 ${response.statusCode}：$detail');
    }
    try {
      final j = json.decode(utf8.decode(response.bodyBytes));
      final content = j['choices']?[0]?['message']?['content'];
      if (content is String && content.trim().isNotEmpty) {
        final text = content.trim();
        _cache.put(cacheKey, text);
        return text;
      }
      throw LlmException('接口未返回解析内容');
    } on LlmException {
      rethrow;
    } catch (e) {
      throw LlmException('响应解析失败：$e');
    }
  }

  /// 测试连通性（用极小请求验证配置）。
  Future<String> testConnection() async {
    if (!_settings.apiConfigured) {
      throw LlmException('请先填写 API 地址与密钥');
    }
    http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(_settings.completionsUrl),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${_settings.apiKey}',
            },
            body: json.encode({
              'model': _settings.apiModel,
              'max_tokens': 8,
              'messages': [
                {'role': 'user', 'content': '回复"OK"两个字母即可'}
              ],
            }),
          )
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      throw LlmException('连接失败：$e');
    }
    if (response.statusCode != 200) {
      throw LlmException('接口返回 ${response.statusCode}');
    }
    final model = _settings.apiModel;
    return model.isEmpty ? '连接成功' : '连接成功（$model）';
  }
}
