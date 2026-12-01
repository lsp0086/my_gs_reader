/// GSPK 打包 CLI。
///
/// 用法（构建前运行，产物进 assets/ 随编译置入 app）：
/// ```
/// dart run tool/poetry_pack/pack.dart [--in chinese-poetry] [--out assets/poetry.pack] [--sample 1000]
/// ```
library;

import 'dart:io';

import 'package:gs_reader/data/s2t.dart';

import 'packer_core.dart';

Future<void> main(List<String> args) async {
  String input = 'chinese-poetry';
  String output = 'assets/poetry.pack';
  var sample = 1000;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--in':
        input = args[++i];
      case '--out':
        output = args[++i];
      case '--sample':
        sample = int.parse(args[++i]);
    }
  }
  final watch = Stopwatch()..start();
  final s2t = S2T.fromMapText(File('assets/s2t_map.txt').readAsStringSync());
  stdout.writeln('s2t 映射: ${s2t.t2sCount()} 对（繁→简），${s2t.s2tCount()} 对（简→繁）');

  final stats = PackStats();
  final items = <CorpusItem>[];
  stdout.writeln('扫描语料: $input');
  scanCorpus(input, items, stats);
  stdout.writeln('解析条目: ${items.length}，去重前集合分布: ${stats.perCollection}');
  stdout.writeln('警告 ${stats.warnings.length} 条, 空条目 ${stats.skippedEmpty} 条');
  for (final w in stats.warnings.take(20)) {
    stdout.writeln('  [警告] $w');
  }

  final unique = dedupAndSort(items, stats, s2t);
  stdout.writeln('去重后: ${unique.length} 条（重复 ${stats.duplicates} 条）');
  stdout.writeln('去重后集合分布: ${stats.perCollectionUnique}');

  stdout.writeln('构建 pack ...');
  final pack = buildPackBytes(unique, s2t);
  final outFile = File(output);
  await outFile.parent.create(recursive: true);
  await outFile.writeAsBytes(pack, flush: true);
  final mb = (pack.length / 1024 / 1024).toStringAsFixed(1);
  stdout.writeln('写出 $output（$mb MB）');

  stdout.writeln('自校验（抽样 $sample）...');
  final errors = verifyPack(pack, unique, s2t, sampleCount: sample);
  if (errors.isNotEmpty) {
    stderr.writeln('校验失败 ${errors.length} 条:');
    for (final e in errors.take(10)) {
      stderr.writeln('  $e');
    }
    exit(1);
  }
  watch.stop();
  stdout.writeln('校验通过。耗时 ${watch.elapsed}');
  stdout.writeln('完成：${unique.length} 篇 / ${stats.perCollectionUnique.length} 个集合 / $mb MB');
}
