/// 诗文列表瓦片：题名 + 作者·首句，细分割线。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/trad_text.dart';

class PoemTile extends StatelessWidget {
  const PoemTile({super.key, required this.item, required this.reader, this.onTap});

  final PoemItem item;
  final GspkReader reader;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: InkColors.hairline, width: 0.6)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.trad(item.title),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                fontFamilyFallback: kSerifFallback,
              ),
            ),
            const SizedBox(height: 4),
            FutureBuilder<Poem>(
              future: Future.value(reader.readPoem(item.index)),
              builder: (context, snap) {
                final firstLine = snap.data?.paragraphs.firstOrNull ?? '';
                final author = item.author.isEmpty ? '佚名' : context.trad(item.author);
                return Text(
                  '${context.trad(author)}  ·  ${context.trad(firstLine)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: InkColors.inkSoft),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

extension _FirstOrNull<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
