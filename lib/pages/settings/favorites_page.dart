/// 收藏列表页。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/pages/poetry/poem_detail_page.dart';
import 'package:gs_reader/pages/settings/batch_import_page.dart';
import 'package:gs_reader/services/favorites_db.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_page_scaffold.dart';
import 'package:gs_reader/widgets/ink_toast.dart';
import 'package:gs_reader/widgets/trad_text.dart';
import 'package:provider/provider.dart';

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final favorites = context.watch<FavoritesService>();
    final entries = favorites.all();

    return InkPageScaffold(
      title: '收藏',
      // 右上角批量导入入口（粘贴清单模糊匹配后批量加入收藏）。
      trailing: IconButton(
        icon: const Icon(Icons.playlist_add,
            size: 21, color: InkColors.inkSoft),
        tooltip: '批量导入收藏',
        onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const BatchImportPage())),
      ),
      body: entries.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.favorite_border,
                      size: 40, color: InkColors.hairline),
                  SizedBox(height: 14),
                  Text('还没有收藏',
                      style: TextStyle(fontSize: 14, color: InkColors.inkFaint)),
                  SizedBox(height: 6),
                  Text('在诗文页点击 ♥，喜欢的篇章会存放在这里',
                      style: TextStyle(fontSize: 12, color: InkColors.inkFaint)),
                ],
              ),
            )
          : ListView.builder(
              itemCount: entries.length,
              itemBuilder: (_, i) {
                final e = entries[i];
                return InkWell(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => PoemDetailPage.fromSnapshot(e.toPoem()))),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    decoration: const BoxDecoration(
                      border: Border(
                          bottom: BorderSide(
                              color: InkColors.hairline, width: 0.6)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.trad(e.title),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w600,
                                    fontFamilyFallback: kSerifFallback),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${e.author.isEmpty ? '佚名' : context.trad(e.author)}  ·  ${context.trad(e.paragraphs.firstOrNull ?? '')}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 12.5, color: InkColors.inkSoft),
                              ),
                            ],
                          ),
                        ),
                        InkWell(
                          onTap: () {
                            favorites.remove(e.key);
                            showInkToast(context, '已取消收藏');
                          },
                          customBorder: const CircleBorder(),
                          child: const SizedBox(
                            width: 38,
                            height: 38,
                            child: Icon(Icons.favorite,
                                size: 19, color: InkColors.vermilion),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

extension _FirstOrNull<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
