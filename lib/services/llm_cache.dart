/// LLM 解析结果缓存：sqlite 持久化，按「模型 + 诗文内容」为键，
/// 避免重复打开同一首诗的解析时重复请求 API。
library;

import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/services/settings_store.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

class LlmCache {
  LlmCache._(this._db);

  final Database _db;

  /// 条目上限，超出按最早写入淘汰，防止库文件无限增长。
  static const _maxEntries = 500;

  static Future<LlmCache> open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true); // sqlite 不会自动创建目录
    final db = sqlite3.open('${dir.path}/llm_cache.db');
    _initTable(db);
    return LlmCache._(db);
  }

  /// 供单测使用。
  factory LlmCache.inMemory() {
    final db = sqlite3.openInMemory();
    _initTable(db);
    return LlmCache._(db);
  }

  static void _initTable(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS llm_cache(
        k TEXT PRIMARY KEY,
        content TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
  }

  /// 缓存键：模型 + 集合 + 标题 + 作者 + 正文。
  /// 换模型或语料重打包（内容变化）后自然失效，无需手动清理。
  static String keyOf(SettingsStore settings, Poem poem) =>
      '${settings.apiModel}\x1f${poem.collection}\x1f${poem.title}'
      '\x1f${poem.author}\x1f${poem.paragraphs.join('\n')}';

  String? lookup(String key) {
    final rows =
        _db.select('SELECT content FROM llm_cache WHERE k = ?', [key]);
    return rows.isEmpty ? null : rows.first['content'] as String;
  }

  void remove(String key) {
    _db.execute('DELETE FROM llm_cache WHERE k = ?', [key]);
  }

  void put(String key, String content) {
    _db.execute(
      'INSERT OR REPLACE INTO llm_cache(k, content, created_at) VALUES(?,?,?)',
      [key, content, DateTime.now().millisecondsSinceEpoch],
    );
    _db.execute(
      'DELETE FROM llm_cache WHERE k IN ('
      'SELECT k FROM llm_cache ORDER BY created_at ASC '
      'LIMIT MAX(0, (SELECT COUNT(*) FROM llm_cache) - $_maxEntries))',
    );
  }

  void dispose() {
    _db.dispose();
  }
}