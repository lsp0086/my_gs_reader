/// 收藏 ↔ 服务器条目映射。
///
/// 服务器只存 (作品名, 作者)；拉取时用内置语料库（GSPK pack，34 万+ 条）
/// 反查还原全量快照后写回本地收藏，正文永不离开客户端。
///
/// 本文件属服务器交互代码，开源时随 lib/remote/ 一并忽略。
library;

import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/services/favorites_db.dart';

import 'account_api.dart' show RemoteFavorite;

class FavoriteSync {
  FavoriteSync(this._favorites, this._reader);

  final FavoritesService _favorites;
  final GspkReader _reader;

  Map<String, int>? _index;

  /// 本地收藏 → 服务器条目列表。
  List<RemoteFavorite> toRemote() => [
        for (final e in _favorites.all()) RemoteFavorite(e.title, e.author),
      ];

  /// 远程条目 → 语料反查 → 合并进本地收藏。
  /// 返回 (还原并入条数, 语料库未命中条数)。
  Future<SyncOutcome> mergeFromRemote(List<RemoteFavorite> items) async {
    final index = await _corpusIndex();
    var added = 0;
    var missed = 0;
    for (final it in items) {
      final i = index['${it.title}\x1f${it.author}'];
      if (i == null) {
        missed++;
        continue;
      }
      final poem = _reader.readPoem(i);
      if (_favorites.isPoemFavorite(poem)) continue;
      _favorites.add(poem);
      added++;
    }
    return SyncOutcome(added, missed);
  }

  /// (title\x1fauthor) → pack 下标，惰性构建并缓存（一次约数百毫秒）。
  Future<Map<String, int>> _corpusIndex() async {
    final cached = _index;
    if (cached != null) return cached;
    final map = <String, int>{};
    for (var i = 0; i < _reader.itemCount; i++) {
      map['${_reader.titleAt(i)}\x1f${_reader.authorAt(i)}'] = i;
    }
    return _index = map;
  }
}

class SyncOutcome {
  const SyncOutcome(this.added, this.missed);

  final int added;
  final int missed;
}
