/// 数据仓库：pack 加载状态门面（provider 注入 UI）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/search_service.dart';
import 'package:gs_reader/data/s2t.dart';

enum RepoStatus { loading, ready, error }

class PoetryRepository extends ChangeNotifier {
  PoetryRepository(this._s2t, {this.assetPath = 'assets/poetry.pack'});

  final S2T _s2t;
  final String assetPath;
  RepoStatus status = RepoStatus.loading;
  GspkReader? reader;
  SearchService? search;
  String? errorMessage;

  /// 归一化器（批量导入匹配等场景复用）。
  S2T get s2t => _s2t;

  Future<void> load() async {
    if (status != RepoStatus.loading) return;
    try {
      // 主 isolate 取资产字节，meta 解析交给独立 isolate（见 GspkReader）。
      final data = await rootBundle.load(assetPath);
      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final r = await GspkReader.loadFromBytes(bytes, s2t: _s2t);
      reader = r;
      search = SearchService(r, _s2t);
      status = RepoStatus.ready;
    } catch (e) {
      errorMessage = e.toString();
      status = RepoStatus.error;
    }
    notifyListeners();
  }
}
