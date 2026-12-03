/// 批量导入收藏：粘贴「标题 作者」清单 → 模糊匹配语料 → 对比勾选 → 批量入收藏。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/data/poem_matcher.dart';
import 'package:gs_reader/data/poetry_repository.dart';
import 'package:gs_reader/services/favorites_db.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_page_scaffold.dart';
import 'package:gs_reader/widgets/ink_toast.dart';
import 'package:gs_reader/widgets/trad_text.dart';
import 'package:provider/provider.dart';

class BatchImportPage extends StatefulWidget {
  const BatchImportPage({super.key});

  @override
  State<BatchImportPage> createState() => _BatchImportPageState();
}

class _BatchImportPageState extends State<BatchImportPage> {
  final _ctrl = TextEditingController();
  bool _matching = false;
  List<PoemMatchResult>? _results;
  int _expanded = -1; // 展开候选列表的行下标（-1 全收起）

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final repo = context.read<PoetryRepository>();
    final reader = repo.reader;
    if (reader == null) return;
    final text = _ctrl.text;
    final matcher = PoemMatcher(reader, repo.s2t);
    final lines = matcher.parseLines(text);
    if (lines.isEmpty) {
      showInkToast(context, '请先粘贴清单（每行一首：标题 作者）');
      return;
    }
    setState(() => _matching = true);
    try {
      final results = await matcher.matchAll(lines);
      if (!mounted) return;
      setState(() {
        _results = results;
        _matching = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _matching = false);
      showInkToast(context, '匹配失败，请重试');
    }
  }

  /// 当前生效的选中候选（notFound 无）。
  PoemMatchCandidate? _selectedOf(PoemMatchResult r) => r.status ==
          LineStatus.notFound
      ? null
      : (r.selected ?? (r.candidates.isEmpty ? null : r.candidates.first));

  bool _favSelected(PoemMatchResult r) {
    final sel = _selectedOf(r);
    if (sel == null) return false;
    final favorites = context.read<FavoritesService>();
    return favorites.isFavorite(
        FavoriteEntry.keyOf(sel.collection, sel.title, sel.author));
  }

  int get _importableCount {
    final results = _results;
    if (results == null) return 0;
    var n = 0;
    for (final r in results) {
      if (_selectedOf(r) != null && !_favSelected(r)) n++;
    }
    return n;
  }

  void _importSelected() {
    final reader = context.read<PoetryRepository>().reader!;
    final favorites = context.read<FavoritesService>();
    var added = 0, skipped = 0;
    for (final r in _results!) {
      final sel = _selectedOf(r);
      if (sel == null) continue;
      if (favorites.isFavorite(
          FavoriteEntry.keyOf(sel.collection, sel.title, sel.author))) {
        skipped++;
        continue;
      }
      favorites.add(reader.readPoem(sel.index));
      added++;
    }
    if (!mounted) return;
    showInkToast(context,
        added == 0 && skipped > 0 ? '所选均已在收藏中' : '已导入 $added 篇${skipped > 0 ? '，跳过已收藏 $skipped 篇' : ''}');
    if (added > 0) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return InkPageScaffold(
      title: '批量导入收藏',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (results == null) ...[
            Expanded(child: _buildInput()),
          ] else ...[
            Expanded(child: _buildResultList(results)),
            _buildBottomBar(results),
          ],
        ],
      ),
    );
  }

  // ---- 输入态 ----

  Widget _buildInput() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      children: [
        const Text(
          '每行一条，格式「标题 作者」，例如：\n青玉案·元夕 辛弃疾\n'
          '分隔符支持空格、Tab、／、— 等；没有作者也能匹配（会稍慢）。',
          style: TextStyle(fontSize: 12.5, color: InkColors.inkFaint, height: 1.8),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _ctrl,
          maxLines: 10,
          minLines: 6,
          style: const TextStyle(
              fontSize: 14.5,
              height: 1.7,
              fontFamilyFallback: kSerifFallback),
          decoration: InputDecoration(
            hintText: '青玉案·元夕 辛弃疾\n卜算子·黄州定慧院寓居作 苏轼\n…',
            hintStyle: const TextStyle(
                fontSize: 13.5, color: InkColors.hairline, height: 1.8),
            filled: true,
            fillColor: InkColors.card,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: InkColors.hairline, width: 0.8),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: InkColors.hairline, width: 0.8),
            ),
          ),
        ),
        const SizedBox(height: 18),
        _ActionCard(
          icon: Icons.manage_search_outlined,
          title: _matching ? '正在匹配…' : '开始匹配',
          subtitle: '逐行在语料库中模糊查找，展示候选供对比勾选',
          onTap: _matching ? null : _start,
        ),
        if (_matching) ...[
          const SizedBox(height: 24),
          const Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                  strokeWidth: 1.6, color: InkColors.vermilion),
            ),
          ),
        ],
      ],
    );
  }

  // ---- 结果态 ----

  Widget _buildResultList(List<PoemMatchResult> results) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      itemCount: results.length,
      itemBuilder: (_, i) {
        return _ImportRowCard(
          result: results[i],
          expanded: _expanded == i,
          onToggleExpand: () => setState(() {
            _expanded = _expanded == i ? -1 : i;
          }),
          onSelect: (c) => setState(() {
            results[i].selected = c;
            _expanded = -1;
          }),
        );
      },
    );
  }

  Widget _buildBottomBar(List<PoemMatchResult> results) {
    final n = _importableCount;
    return Container(
      decoration: const BoxDecoration(
        color: InkColors.paper,
        border: Border(top: BorderSide(color: InkColors.hairline, width: 0.8)),
      ),
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '共 ${results.length} 行 · 未找到 '
              '${results.where((r) => r.status == LineStatus.notFound).length} 行',
              style: const TextStyle(
                  fontSize: 12.5, color: InkColors.inkFaint),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: InkColors.vermilion,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: n > 0 ? _importSelected : null,
            child: Text('导入所选 ($n)',
                style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    fontFamilyFallback: kSerifFallback)),
          ),
        ],
      ),
    );
  }
}

// ---- 行卡片 ----

class _ImportRowCard extends StatefulWidget {
  const _ImportRowCard({
    required this.result,
    required this.expanded,
    required this.onToggleExpand,
    required this.onSelect,
  });

  final PoemMatchResult result;
  final bool expanded;
  final VoidCallback onToggleExpand;
  final ValueChanged<PoemMatchCandidate> onSelect;

  @override
  State<_ImportRowCard> createState() => _ImportRowCardState();
}

class _ImportRowCardState extends State<_ImportRowCard> {
  String? _preview; // 选中候选的首句

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadPreview();
  }

  @override
  void didUpdateWidget(covariant _ImportRowCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSel = oldWidget.result.selected;
    final newSel = widget.result.selected;
    if (oldSel?.index != newSel?.index) _loadPreview();
  }

  void _loadPreview() {
    final sel = widget.result.selected ??
        (widget.result.candidates.isEmpty
            ? null
            : widget.result.candidates.first);
    if (sel == null) return;
    final reader = context.read<PoetryRepository>().reader;
    if (reader == null) return;
    final poem = reader.readPoem(sel.index);
    if (!mounted) return;
    setState(
        () => _preview = poem.paragraphs.isEmpty ? null : poem.paragraphs.first);
  }

  /// 已收藏判定（针对任意候选）。
  bool _isFav(PoemMatchCandidate c) {
    final favorites = context.read<FavoritesService>();
    return favorites
        .isFavorite(FavoriteEntry.keyOf(c.collection, c.title, c.author));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final sel =
        r.selected ?? (r.candidates.isEmpty ? null : r.candidates.first);
    final fav = sel != null && _isFav(sel);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: InkColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: InkColors.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    r.line.raw,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: r.status == LineStatus.notFound
                          ? InkColors.inkFaint
                          : InkColors.ink,
                      fontFamilyFallback: kSerifFallback,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _statusChip(r, fav),
              ],
            ),
          ),
          if (sel != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
              child: Text(
                '${context.trad(sel.title)} · ${sel.author.isEmpty ? '佚名' : context.trad(sel.author)}'
                '  ·  ${sel.collection}  ·  ${(sel.score * 100).toStringAsFixed(0)}%',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12.5, color: InkColors.inkSoft),
              ),
            ),
            if (_preview != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                child: Text(
                  context.trad(_preview!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12, color: InkColors.inkFaint),
                ),
              ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
            child: Row(
              children: [
                if (r.candidates.length > 1)
                  InkWell(
                    onTap: widget.onToggleExpand,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      child: Text(
                        widget.expanded ? '收起候选' : '其他候选 (${r.candidates.length - 1})',
                        style: const TextStyle(
                            fontSize: 12.5, color: InkColors.vermilion),
                      ),
                    ),
                  ),
                const Spacer(),
              ],
            ),
          ),
          if (widget.expanded)
            Container(
              decoration: const BoxDecoration(
                border: Border(
                    top: BorderSide(color: InkColors.hairline, width: 0.6)),
              ),
              child: Column(
                children: [
                  for (final c in r.candidates)
                    _candidateRow(r, c),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _candidateRow(PoemMatchResult r, PoemMatchCandidate c) {
    final cur = r.selected ?? (r.candidates.isEmpty ? null : r.candidates.first);
    final chosen = cur?.index == c.index;
    final fav = _isFav(c);
    return InkWell(
      onTap: () => widget.onSelect(c),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(
              chosen
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 17,
              color: chosen ? InkColors.vermilion : InkColors.hairline,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${context.trad(c.title)} · ${c.author.isEmpty ? '佚名' : context.trad(c.author)}'
                ' · ${c.collection} · ${(c.score * 100).toStringAsFixed(0)}%',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13, color: InkColors.inkSoft),
              ),
            ),
            if (fav) ...[
              const SizedBox(width: 6),
              const Icon(Icons.check_circle_outline,
                  size: 15, color: InkColors.inkFaint),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statusChip(PoemMatchResult r, bool fav) {
    final (text, color) = switch (r.status) {
      _ when fav => ('已收藏', InkColors.inkFaint),
      LineStatus.autoSelected => ('高置信', const Color(0xFF4A7A4E)),
      LineStatus.ambiguous => ('多候选', const Color(0xFF9A7B2D)),
      LineStatus.lowScore => ('低相似', const Color(0xFF9A7B2D)),
      LineStatus.notFound => ('未找到', InkColors.vermilion),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 11.5, color: color, fontWeight: FontWeight.w600)),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // 本地 Material：把 Ink 装饰约束在本卡片的 ink 层（随 ListView 视口裁剪），
    // 否则会画到根 Material 的全屏 ink 层，上滚时透到页面顶部安全区外。
    return Material(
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
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: InkColors.vermilionFaint,
                  borderRadius: BorderRadius.circular(9),
                ),
                child:
                    Icon(icon, size: 21, color: InkColors.vermilion),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            fontFamilyFallback: kSerifFallback)),
                    const SizedBox(height: 3),
                    Text(subtitle,
                        style: const TextStyle(
                            fontSize: 12, color: InkColors.inkFaint)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
