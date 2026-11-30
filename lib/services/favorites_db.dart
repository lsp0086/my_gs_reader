/// 收藏服务：本地 sqlite，存全量快照（重打包语料不丢收藏）。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// 收藏条目（含正文快照）。
class FavoriteEntry {
  FavoriteEntry({
    required this.key,
    required this.collection,
    required this.title,
    required this.author,
    required this.paragraphs,
    this.notes = const [],
    required this.createdAt,
  });

  final String key; // collection\x1ftitle\x1fauthor
  final String collection;
  final String title;
  final String author;
  final List<String> paragraphs;
  final List<String> notes;
  final int createdAt;

  static String keyOf(String collection, String title, String author) =>
      '$collection\x1f$title\x1f$author';

  Map<String, dynamic> toJson() => {
        'collection': collection,
        'title': title,
        'author': author,
        'paragraphs': paragraphs,
        'notes': notes,
        'createdAt': createdAt,
      };

  static FavoriteEntry fromJson(Map<String, dynamic> j) => FavoriteEntry(
        key: keyOf(j['collection'] as String? ?? '', j['title'] as String? ?? '',
            j['author'] as String? ?? ''),
        collection: j['collection'] as String? ?? '',
        title: j['title'] as String? ?? '',
        author: j['author'] as String? ?? '',
        paragraphs:
            ((j['paragraphs'] as List?) ?? const []).map((e) => e.toString()).toList(),
        notes: ((j['notes'] as List?) ?? const []).map((e) => e.toString()).toList(),
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );

  Poem toPoem() => Poem(
        index: -1,
        collection: collection,
        title: title,
        author: author,
        paragraphs: paragraphs,
        notes: notes,
      );
}

class FavoritesService extends ChangeNotifier {
  FavoritesService._(this._db) {
    _reloadKeys();
  }

  final Database _db;
  late Set<String> _keys;

  static Future<FavoritesService> open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true); // sqlite 不会自动创建目录
    final db = sqlite3.open('${dir.path}/favorites.db');
    _initTable(db);
    return FavoritesService._(db);
  }

  /// 供单测使用。
  factory FavoritesService.inMemory() {
    final db = sqlite3.openInMemory();
    _initTable(db);
    return FavoritesService._(db);
  }

  static void _initTable(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS favorites(
        k TEXT PRIMARY KEY,
        collection TEXT NOT NULL,
        title TEXT NOT NULL,
        author TEXT NOT NULL,
        paragraphs TEXT NOT NULL,
        notes TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
  }

  void _reloadKeys() {
    _keys = _db
        .select('SELECT k FROM favorites')
        .map((r) => r['k'] as String)
        .toSet();
  }

  int get count => _keys.length;

  bool isFavorite(String key) => _keys.contains(key);

  bool isPoemFavorite(Poem p) =>
      isFavorite(FavoriteEntry.keyOf(p.collection, p.title, p.author));

  /// 返回收藏后的状态（true = 已收藏）。
  bool toggle(Poem p) {
    final key = FavoriteEntry.keyOf(p.collection, p.title, p.author);
    if (_keys.contains(key)) {
      remove(key);
      return false;
    }
    add(p);
    return true;
  }

  void add(Poem p) {
    final key = FavoriteEntry.keyOf(p.collection, p.title, p.author);
    if (_keys.contains(key)) return;
    _db.execute(
      'INSERT INTO favorites(k, collection, title, author, paragraphs, notes, created_at) VALUES(?,?,?,?,?,?,?)',
      [
        key,
        p.collection,
        p.title,
        p.author,
        json.encode(p.paragraphs),
        json.encode(p.notes),
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    _keys.add(key);
    notifyListeners();
  }

  void remove(String key) {
    _db.execute('DELETE FROM favorites WHERE k = ?', [key]);
    _keys.remove(key);
    notifyListeners();
  }

  List<FavoriteEntry> all() {
    final rows = _db.select(
        'SELECT k, collection, title, author, paragraphs, notes, created_at '
        'FROM favorites ORDER BY created_at DESC');
    return rows.map((r) {
      return FavoriteEntry(
        key: r['k'] as String,
        collection: r['collection'] as String,
        title: r['title'] as String,
        author: r['author'] as String,
        paragraphs:
            (json.decode(r['paragraphs'] as String) as List? ?? const [])
                .map((e) => e.toString())
                .toList(),
        notes: (json.decode(r['notes'] as String) as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        createdAt: r['created_at'] as int,
      );
    }).toList();
  }

  /// 导出 JSON（含格式版本号）。
  Map<String, dynamic> exportJson() => {
        'type': 'gs_reader_favorites',
        'version': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'favorites': all().map((e) => e.toJson()).toList(),
      };

  /// 导入合并（按 key 去重），返回新加入条数。
  int importMerge(Map<String, dynamic> data) {
    if (data['type'] != 'gs_reader_favorites') {
      throw const FormatException('不是有效的收藏备份文件');
    }
    final list = data['favorites'];
    if (list is! List) throw const FormatException('备份内容缺失');
    var added = 0;
    for (final raw in list) {
      if (raw is! Map<String, dynamic>) continue;
      final e = FavoriteEntry.fromJson(raw);
      if (_keys.contains(e.key)) continue;
      _db.execute(
        'INSERT INTO favorites(k, collection, title, author, paragraphs, notes, created_at) VALUES(?,?,?,?,?,?,?)',
        [
          e.key,
          e.collection,
          e.title,
          e.author,
          json.encode(e.paragraphs),
          json.encode(e.notes),
          e.createdAt == 0 ? DateTime.now().millisecondsSinceEpoch : e.createdAt,
        ],
      );
      _keys.add(e.key);
      added++;
    }
    if (added > 0) notifyListeners();
    return added;
  }

  @override
  void dispose() {
    _db.dispose();
    super.dispose();
  }
}
