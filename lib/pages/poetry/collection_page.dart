/// 集合列表页：按集合浏览全部条目（ListView.builder 惰性构建）。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/data/poetry_repository.dart';
import 'package:gs_reader/pages/poetry/poem_detail_page.dart';
import 'package:gs_reader/widgets/ink_page_scaffold.dart';
import 'package:gs_reader/widgets/poem_tile.dart';
import 'package:provider/provider.dart';

class CollectionPage extends StatelessWidget {
  const CollectionPage({super.key, required this.collectionId});

  final int collectionId;

  @override
  Widget build(BuildContext context) {
    final reader = context.watch<PoetryRepository>().reader!;
    final name = reader.collectionName(collectionId);
    final items = reader.itemsOfCollection(collectionId);

    return InkPageScaffold(
      title: name,
      body: ListView.builder(
        itemCount: items.length,
        itemBuilder: (_, i) {
          final index = items[i];
          final item = reader.itemAt(index);
          return PoemTile(
            item: item,
            reader: reader,
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => PoemDetailPage.fromIndex(index))),
          );
        },
      ),
    );
  }
}
