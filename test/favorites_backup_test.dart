/// 收藏服务单测：内存库 CRUD + 备份导出导入往返。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/services/favorites_db.dart';

Poem _poem(String title, String author, String line) => Poem(
      index: 0,
      collection: '全唐诗',
      title: title,
      author: author,
      paragraphs: [line],
    );

void main() {
  late FavoritesService db;

  setUp(() {
    db = FavoritesService.inMemory();
  });

  test('toggle 收藏与取消', () {
    final p = _poem('静夜思', '李白', '床前明月光');
    expect(db.count, 0);
    expect(db.toggle(p), isTrue);
    expect(db.count, 1);
    expect(db.isPoemFavorite(p), isTrue);
    expect(db.toggle(p), isFalse);
    expect(db.count, 0);
  });

  test('导出→导入合并去重', () {
    final a = _poem('静夜思', '李白', '床前明月光');
    final b = _poem('春晓', '孟浩然', '春眠不觉晓');
    db.add(a);
    db.add(b);

    final exported = db.exportJson();
    expect(exported['type'], 'gs_reader_favorites');

    // 新库导入两次：第一次 2 篇新增，第二次全部去重。
    final other = FavoritesService.inMemory();
    expect(other.importMerge(exported), 2);
    expect(other.importMerge(exported), 0);
    expect(other.count, 2);
    expect(other.all().map((e) => e.title), containsAll(['静夜思', '春晓']));
  });

  test('错误格式拒绝导入', () {
    expect(() => db.importMerge({'type': 'other'}), throwsFormatException);
  });
}
