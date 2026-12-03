/// 诗文 tab：搜索 + 集合浏览 + 随机一首。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gs_reader/data/poetry_repository.dart';
import 'package:gs_reader/data/search_service.dart';
import 'package:gs_reader/pages/poetry/collection_page.dart';
import 'package:gs_reader/pages/poetry/poem_detail_page.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_search_field.dart';
import 'package:gs_reader/widgets/ink_toast.dart';
import 'package:gs_reader/widgets/poem_tile.dart';
import 'package:provider/provider.dart';

/// 头部浮岛总高度：标题行 56（10+40+6）+ 搜索栏 54（4+40+10）。
/// 列表层依此让位，静止态与改动前逐像素一致。
const double _kHeaderHeight = 110;

class PoetryTab extends StatefulWidget {
  const PoetryTab({super.key});

  @override
  State<PoetryTab> createState() => _PoetryTabState();
}

class _PoetryTabState extends State<PoetryTab> {
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<SearchHit>? _quickHits;
  List<int>? _fullHits;
  bool _fullSearching = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String q) {
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() {
        _quickHits = null;
        _fullHits = null;
        _fullSearching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 200), () {
      final search = context.read<PoetryRepository>().search;
      if (search == null) return;
      setState(() {
        _quickHits = search.quickSearch(q);
        _fullHits = null;
      });
    });
  }

  Future<void> _runFullTextSearch() async {
    final repo = context.read<PoetryRepository>();
    final search = repo.search;
    if (search == null) return;
    setState(() => _fullSearching = true);
    try {
      final hits = await search.fullTextSearch(_searchCtrl.text);
      if (!mounted) return;
      setState(() {
        _fullHits = hits;
        _fullSearching = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _fullSearching = false);
      showInkToast(context, '全文搜索失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<PoetryRepository>();
    final reader = repo.reader!;
    final querying = _searchCtrl.text.trim().isNotEmpty;

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          // 列表层：让出头部浮岛高度，静止态不被遮挡。
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.only(top: _kHeaderHeight),
              child: querying ? _buildSearchResults() : _buildCollections(reader),
            ),
          ),
          // 头部浮岛（绘于列表上层）：诗文标题 + 搜索栏。
          // 底部垫与根背景同色的不透明底色：列表项上滚越过其下边缘时被遮挡，
          // 不再从标题/搜索栏“透过去”。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ColoredBox(
              color: InkColors.paper,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 头部：标题 + 随机一首。
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 12, 6),
                    child: Row(
                      children: [
                        const Text('诗文',
                            style: TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 6,
                                fontFamilyFallback: kSerifFallback)),
                        const Spacer(),
                        InkWell(
                          onTap: () {
                            final poem = reader.randomPoem();
                            Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) =>
                                    PoemDetailPage.fromIndex(poem.index)));
                          },
                          customBorder: const CircleBorder(),
                          child: const Tooltip(
                            message: '随机一首',
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Icon(Icons.shuffle_outlined,
                                  size: 21, color: InkColors.inkSoft),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                    child: InkSearchField(
                      controller: _searchCtrl,
                      onChanged: _onQueryChanged,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---- 搜索结果 ----
  Widget _buildSearchResults() {
    final repo = context.read<PoetryRepository>();
    final reader = repo.reader!;

    if (_fullSearching) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                  strokeWidth: 1.6, color: InkColors.vermilion),
            ),
            SizedBox(height: 12),
            Text('翻检全集…', style: TextStyle(fontSize: 12.5, color: InkColors.inkFaint)),
          ],
        ),
      );
    }

    if (_fullHits != null) {
      final hits = _fullHits!;
      return Column(
        children: [
          _resultHeader('${hits.length} 条全文结果', showFullText: false),
          Expanded(
            child: hits.isEmpty
                ? _EmptyHint('未在正文中找到相关诗句')
                : ListView.builder(
                    itemCount: hits.length,
                    itemBuilder: (_, i) {
                      final item = reader.itemAt(hits[i]);
                      return PoemTile(
                        item: item,
                        reader: reader,
                        onTap: () => _openDetail(hits[i]),
                      );
                    },
                  ),
          ),
        ],
      );
    }

    final hits = _quickHits ?? const <SearchHit>[];
    final fuzzy = hits.isNotEmpty && hits.any((h) => h.isFuzzy);
    return Column(
      children: [
        _resultHeader(
            fuzzy ? '${hits.length} 条模糊匹配结果' : '${hits.length} 条题名/作者结果',
            showFullText: true),
        Expanded(
          child: hits.isEmpty
              ? _EmptyHint('未找到相关诗题或作者\n试试「搜索全文」')
              : ListView.builder(
                  itemCount: hits.length,
                  itemBuilder: (_, i) {
                    final item = reader.itemAt(hits[i].index);
                    return PoemTile(
                      item: item,
                      reader: reader,
                      onTap: () => _openDetail(hits[i].index),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _resultHeader(String text, {required bool showFullText}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 4, 14, 8),
      child: Row(
        children: [
          Text(text, style: const TextStyle(fontSize: 12, color: InkColors.inkFaint)),
          const Spacer(),
          if (showFullText)
            InkWell(
              onTap: _runFullTextSearch,
              borderRadius: BorderRadius.circular(6),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text('搜索全文',
                    style: TextStyle(
                        fontSize: 12.5,
                        color: InkColors.vermilion,
                        fontWeight: FontWeight.w500)),
              ),
            ),
          if (!showFullText)
            InkWell(
              onTap: () => setState(() {
                _fullHits = null;
                _quickHits = context.read<PoetryRepository>().search
                    ?.quickSearch(_searchCtrl.text);
              }),
              borderRadius: BorderRadius.circular(6),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text('返回题名结果',
                    style: TextStyle(fontSize: 12.5, color: InkColors.inkSoft)),
              ),
            ),
        ],
      ),
    );
  }

  // ---- 集合浏览 ----
  Widget _buildCollections(dynamic reader) {
    final names = reader.collections as List<String>;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      itemCount: names.length,
      itemBuilder: (_, i) {
        final count = (reader.itemsOfCollection(i) as List<int>).length;
        return _CollectionCard(
          name: names[i],
          count: count,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CollectionPage(collectionId: i))),
        );
      },
    );
  }

  void _openDetail(int index) {
    Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PoemDetailPage.fromIndex(index)));
  }
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard(
      {required this.name, required this.count, required this.onTap});
  final String name;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      // 本地 Material：让 Ink 装饰/水波纹画在本卡片的 ink 层（裁剪到卡片边界），
      // 而不是根 Material 的全屏 ink 层——否则列表上滚时卡片背景会越过 ListView
      // 视口往上画，透到状态栏与「诗文」标题之间（内容被视口裁掉、背景却没有）。
      child: Material(
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Ink(
          decoration: BoxDecoration(
            color: InkColors.card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: InkColors.hairline, width: 0.8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                // 朱砂侧标。
                Container(
                  width: 3,
                  height: 26,
                  decoration: BoxDecoration(
                    color: InkColors.vermilion.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 2,
                      fontFamilyFallback: kSerifFallback,
                    ),
                  ),
                ),
                Text('$count 篇',
                    style: const TextStyle(
                        fontSize: 12, color: InkColors.inkFaint)),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right,
                    size: 16, color: InkColors.inkFaint),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13, color: InkColors.inkFaint, height: 1.8),
      ),
    );
  }
}
