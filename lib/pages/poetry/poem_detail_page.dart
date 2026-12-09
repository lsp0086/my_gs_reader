/// 诗文详情页：serif 大字排版、收藏、LLM 解析、复制。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/poetry_repository.dart';
import 'package:gs_reader/services/favorites_db.dart';
import 'package:gs_reader/services/llm_service.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_page_scaffold.dart';
import 'package:gs_reader/widgets/ink_toast.dart';
import 'package:gs_reader/widgets/trad_text.dart';
import 'package:provider/provider.dart';

class PoemDetailPage extends StatefulWidget {
  const PoemDetailPage.fromIndex(this.index, {super.key})
      : _future = null,
        _poem = null;

  /// 从收藏快照打开（不依赖语料索引）。
  const PoemDetailPage.fromSnapshot(Poem poem, {super.key})
      : index = null,
        _future = null,
        _poem = poem;

  const PoemDetailPage.fromFuture(Future<Poem> future, {super.key})
      : index = null,
        _future = future,
        _poem = null;

  final int? index;
  final Future<Poem>? _future;
  final Poem? _poem;

  @override
  State<PoemDetailPage> createState() => _PoemDetailPageState();
}

class _PoemDetailPageState extends State<PoemDetailPage> {
  Poem? _poem;
  bool _fav = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final Poem poem;
      if (widget._poem != null) {
        poem = widget._poem!;
      } else if (widget._future != null) {
        poem = await widget._future!;
      } else {
        poem = context.read<PoetryRepository>().reader!.readPoem(widget.index!);
      }
      if (!mounted) return;
      final fav = context.read<FavoritesService>();
      setState(() {
        _poem = poem;
        _fav = fav.isPoemFavorite(poem);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final poem = _poem;
    return InkPageScaffold(
      title: poem == null ? '' : context.trad(poem.title),
      trailing: poem == null
          ? null
          : _FavButton(
              active: _fav,
              onTap: () {
                final fav = context.read<FavoritesService>();
                final now = fav.toggle(poem);
                setState(() => _fav = now);
                showInkToast(context, now ? '已加入收藏' : '已取消收藏');
              },
            ),
      body: poem == null
          ? (_error != null
              ? Center(
                  child: Text('加载失败：$_error',
                      style: const TextStyle(
                          fontSize: 13, color: InkColors.inkFaint)))
              : const Center(
                  child: CircularProgressIndicator(
                      strokeWidth: 1.6, color: InkColors.vermilion)))
          : _PoemBody(poem: poem),
    );
  }
}

class _FavButton extends StatelessWidget {
  const _FavButton({required this.active, required this.onTap});
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: SizedBox(
        width: 42,
        height: 42,
        child: Icon(
          active ? Icons.favorite : Icons.favorite_border,
          size: 21,
          color: active ? InkColors.vermilion : InkColors.inkSoft,
        ),
      ),
    );
  }
}

class _PoemBody extends StatelessWidget {
  const _PoemBody({required this.poem});
  final Poem poem;

  /// 长散文（论语/蒙学等）左对齐，短诗居中。
  bool get _leftAligned =>
      poem.paragraphs.any((p) => p.length > 30);

  @override
  Widget build(BuildContext context) {
    final author = poem.author.isEmpty ? '佚名' : poem.author;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 30),
            child: Column(
              crossAxisAlignment: _leftAligned
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Text(
                  context.trad(poem.title),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                      letterSpacing: 2,
                      fontFamilyFallback: kSerifFallback),
                ),
                const SizedBox(height: 10),
                Text(
                  poem.collection == '蒙学' || poem.collection == '论语'
                      ? context.trad(author)
                      : '${context.trad(author)} · ${poem.collection}',
                  style: const TextStyle(fontSize: 13.5, color: InkColors.inkSoft),
                ),
                const SizedBox(height: 22),
                Text('❖',
                    style: TextStyle(
                        fontSize: 11,
                        color: InkColors.vermilion.withValues(alpha: 0.8))),
                const SizedBox(height: 22),
                for (final p in poem.paragraphs) ...[
                  Text(
                    context.trad(p),
                    textAlign: _leftAligned ? TextAlign.start : TextAlign.center,
                    style: poemTextStyle(18, height: 2.05),
                  ),
                  const SizedBox(height: 6),
                ],
                if (poem.notes.isNotEmpty) ...[
                  const SizedBox(height: 26),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: InkColors.deepPaper.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('注',
                            style: TextStyle(
                                fontSize: 12.5,
                                color: InkColors.vermilion,
                                letterSpacing: 4,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        for (final n in poem.notes)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(context.trad(n),
                                style: const TextStyle(
                                    fontSize: 13,
                                    color: InkColors.inkSoft,
                                    height: 1.8)),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
        _buildActionBar(context),
      ],
    );
  }

  Widget _buildActionBar(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: InkColors.card,
        border: Border(top: BorderSide(color: InkColors.hairline, width: 0.8)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(
            children: [
              Expanded(
                child: _Action(
                  icon: context.watch<FavoritesService>().isPoemFavorite(poem)
                      ? Icons.favorite
                      : Icons.favorite_border,
                  label: '收藏',
                  color: context.watch<FavoritesService>().isPoemFavorite(poem)
                      ? InkColors.vermilion
                      : InkColors.inkSoft,
                  onTap: () {
                    final fav = context.read<FavoritesService>();
                    final now = fav.toggle(poem);
                    showInkToast(context, now ? '已加入收藏' : '已取消收藏');
                  },
                ),
              ),
              Expanded(
                child: _Action(
                  icon: Icons.auto_awesome_outlined,
                  label: '解析',
                  color: InkColors.inkSoft,
                  onTap: () => _showAnalysis(context),
                ),
              ),
              Expanded(
                child: _Action(
                  icon: Icons.copy_outlined,
                  label: '复制',
                  color: InkColors.inkSoft,
                  onTap: () {
                    Clipboard.setData(ClipboardData(text:
                        '${context.trad(poem.title)}\n'
                        '${poem.author.isEmpty ? '' : '${context.trad(poem.author)}\n'}'
                        '${poem.paragraphs.map(context.trad).join('\n')}'));
                    showInkToast(context, '已复制全文');
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAnalysis(BuildContext context) {
    final llm = context.read<LlmService>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AnalysisSheet(llm: llm, poem: poem),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(height: 3),
          Text(label, style: TextStyle(fontSize: 11, color: color)),
        ],
      ),
    );
  }
}

class _AnalysisSheet extends StatefulWidget {
  const _AnalysisSheet({required this.llm, required this.poem});
  final LlmService llm;
  final Poem poem;

  @override
  State<_AnalysisSheet> createState() => _AnalysisSheetState();
}

class _AnalysisSheetState extends State<_AnalysisSheet> {
  late Future<String> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.llm.explainPoem(widget.poem);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: InkColors.paper,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.72),
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 抓手。
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 6),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: InkColors.hairline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                const SizedBox(width: 20),
                Text('诗词解析 · ${context.trad(widget.poem.title)}',
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        fontFamilyFallback: kSerifFallback)),
                const Spacer(),
                InkWell(
                  onTap: () => Navigator.of(context).pop(),
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(Icons.close, size: 19, color: InkColors.inkSoft),
                  ),
                ),
              ],
            ),
            const Divider(),
            Expanded(
              child: FutureBuilder<String>(
                future: _future,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                strokeWidth: 1.6, color: InkColors.vermilion),
                          ),
                          const SizedBox(height: 12),
                          Text('正在研读「${context.trad(widget.poem.title)}」…',
                              style: const TextStyle(
                                  fontSize: 12.5, color: InkColors.inkFaint)),
                        ],
                      ),
                    );
                  }
                  if (snap.hasError) {
                    final msg = snap.error is LlmException
                        ? (snap.error as LlmException).message
                        : snap.error.toString();
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(msg,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 13.5, color: InkColors.inkSoft, height: 1.7)),
                          const SizedBox(height: 16),
                          OutlinedButton(
                            onPressed: () =>
                                setState(() => _future = widget.llm.explainPoem(widget.poem)),
                            style: OutlinedButton.styleFrom(
                                foregroundColor: InkColors.vermilion,
                                side: const BorderSide(color: InkColors.vermilion)),
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    );
                  }
                  return Column(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
                          child: _AnalysisText(text: snap.data!),
                        ),
                      ),
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: TextButton.icon(
                          onPressed: () => setState(() => _future = widget.llm
                              .explainPoem(widget.poem, forceRefresh: true)),
                          icon: const Icon(Icons.refresh,
                              size: 16, color: InkColors.inkSoft),
                          label: const Text('重新解析',
                              style: TextStyle(
                                  fontSize: 12.5, color: InkColors.inkSoft)),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

/// 解析文本按【段落标题】切分排版。
class _AnalysisText extends StatelessWidget {
  const _AnalysisText({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final lines = text.split('\n');
    final widgets = <Widget>[];
    for (final line in lines) {
      final t = line.trim();
      if (t.isEmpty) {
        widgets.add(const SizedBox(height: 8));
        continue;
      }
      final isHeading =
          t.startsWith('【') || t.startsWith('[') || t.endsWith('：') || t.endsWith(':');
      widgets.add(
        Text(
          t,
          style: isHeading
              ? const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: InkColors.vermilion,
                  height: 1.8)
              : const TextStyle(fontSize: 14.5, color: InkColors.ink, height: 1.9),
        ),
      );
      widgets.add(const SizedBox(height: 4));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }
}
