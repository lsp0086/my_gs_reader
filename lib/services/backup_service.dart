/// 备份服务：收藏导出/导入。
///
/// 桌面端用 file_selector 保存到任意位置；移动端写入文档目录后调起系统分享。
library;

import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:gs_reader/services/favorites_db.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class BackupResult {
  BackupResult(this.message, {this.path});
  final String message;
  final String? path;
}

class BackupService {
  BackupService(this._favorites);

  final FavoritesService _favorites;

  static bool get _isDesktop =>
      !kIsWebBool &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  static const bool kIsWebBool = false; // 本应用不支持 web，占位避免引入 flutter_web 判断

  /// 导出收藏 JSON。返回结果描述。
  Future<BackupResult> exportFavorites() async {
    final entries = _favorites.all();
    if (entries.isEmpty) {
      return BackupResult('还没有收藏，先去收藏几篇吧');
    }
    final json = const JsonEncoder.withIndent('  ').convert(_favorites.exportJson());
    final name =
        'gs_reader_backup_${DateTime.now().toIso8601String().substring(0, 10)}.json';

    if (_isDesktop) {
      final location = await getSaveLocation(suggestedName: name);
      if (location == null) return BackupResult('已取消导出');
      await File(location.path).writeAsString(json, flush: true);
      return BackupResult('已导出 ${entries.length} 篇收藏', path: location.path);
    }
    // 移动端：写文档目录 + 系统分享。
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/$name');
    await file.writeAsString(json, flush: true);
    await Share.shareXFiles(
      [XFile(file.path)],
      subject: '古诗词典收藏备份',
      text: '古诗词典收藏备份（${entries.length} 篇）',
    );
    return BackupResult('已生成备份文件（${entries.length} 篇）', path: file.path);
  }

  /// 导入收藏（合并去重）。返回结果描述。
  Future<BackupResult> importFavorites() async {
    const typeGroup = XTypeGroup(label: 'JSON 备份', extensions: ['json']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return BackupResult('已取消导入');
    final text = await file.readAsString();
    final data = json.decode(text);
    if (data is! Map<String, dynamic>) {
      return BackupResult('备份文件格式不正确');
    }
    final added = _favorites.importMerge(data);
    return BackupResult(
        added > 0 ? '已导入 $added 篇新收藏' : '备份中的收藏均已存在');
  }
}
