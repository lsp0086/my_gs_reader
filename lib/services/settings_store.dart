/// 偏好设置（API 接入配置等），shared_preferences 存储。
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs);

  final SharedPreferences _prefs;

  static const _kBaseUrl = 'api_base_url';
  static const _kApiKey = 'api_key';
  static const _kModel = 'api_model';

  String get apiBaseUrl => _prefs.getString(_kBaseUrl) ?? '';
  String get apiKey => _prefs.getString(_kApiKey) ?? '';
  String get apiModel => _prefs.getString(_kModel) ?? '';
  bool get apiConfigured => apiBaseUrl.isNotEmpty && apiKey.isNotEmpty;

  /// 规范化 baseUrl：去尾部斜杠，若未含 /chat/completions 则补全。
  String get completionsUrl {
    var base = apiBaseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.isEmpty) return base;
    if (base.endsWith('/chat/completions')) return base;
    return '$base/chat/completions';
  }

  Future<void> saveApi({
    required String baseUrl,
    required String apiKey,
    required String model,
  }) async {
    await _prefs.setString(_kBaseUrl, baseUrl.trim());
    await _prefs.setString(_kApiKey, apiKey.trim());
    await _prefs.setString(_kModel, model.trim());
    notifyListeners();
  }
}
