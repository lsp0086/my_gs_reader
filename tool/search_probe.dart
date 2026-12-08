/// 搜索探针：对 assets/poetry.pack 跑一批唐宋元明名家名篇的 quickSearch。
/// 用法：dart run tool/search_probe.dart
import 'dart:io';

import 'package:gs_reader/data/gspk_reader.dart';
import 'package:gs_reader/data/s2t.dart';
import 'package:gs_reader/data/search_service.dart';

const _queries = <String, String>{
  '静夜思': '李白', '将进酒': '李白', '望庐山瀑布': '李白', '早发白帝城': '李白',
  '赠汪伦': '李白', '黄鹤楼送孟浩然之广陵': '李白', '蜀道难': '李白', '月下独酌': '李白',
  '独坐敬亭山': '李白', '望天门山': '李白', '行路难': '李白', '梦游天姥吟留别': '李白',
  '春望': '杜甫', '登高': '杜甫', '茅屋为秋风所破歌': '杜甫',
  '长恨歌': '白居易', '琵琶行': '白居易', '钱塘湖春行': '白居易',
  '山居秋暝': '王维', '春晓': '孟浩然', '清明': '杜牧', '锦瑟': '李商隐',
  '出塞': '王昌龄', '游子吟': '孟郊', '江雪': '柳宗元', '陋室铭': '刘禹锡',
  '水调歌头': '苏轼', '念奴娇': '苏轼', '如梦令': '李清照', '青玉案': '辛弃疾',
  '示儿': '陆游', '小池': '杨万里', '泊船瓜洲': '王安石', '渔家傲': '范仲淹',
  '雨霖铃': '柳永', '鹊桥仙': '秦观', '满江红': '岳飞', '游园不值': '叶绍翁',
  '天净沙': '马致远', '山坡羊': '张养浩', '墨梅': '王冕', '窦娥冤': '关汉卿',
  '石灰吟': '于谦', '桃花庵歌': '唐寅', '临江仙': '杨慎',
  // 近现代作者补录与同词牌副题回归探针。
  '念奴娇·鸟儿问答': '毛泽东', '念奴娇·昆仑': '毛泽东',
  '念奴娇·井冈山': '毛泽东', '春日偶成': '周恩来', '青松': '陈毅',
  '题蒋卫平遗像': '李大钊', '江南第一燕': '瞿秋白',
  '金黄的稻束': '郑敏', '回答': '北岛', '致橡树': '舒婷',
  '在哈尔盖仰望星空': '西川', '尚义街六号': '于坚', '慈 航': '昌耀',
  '太行春感': '朱德', '九十初度': '董必武', '油岩题壁': '叶剑英',
};

void main() async {
  final s2t = S2T.fromMapText(await File('assets/s2t_map.txt').readAsString());
  final bytes = await File('assets/poetry.pack').readAsBytes();
  final reader = await GspkReader.loadFromBytes(bytes, s2t: s2t);
  print('pack items: ${reader.itemCount}');
  final search = SearchService(reader, s2t);
  var miss = 0;
  _queries.forEach((q, expectAuthor) {
    final hits = search.quickSearch(q);
    var ok = false;
    String got = '';
    for (final h in hits) {
      final a = reader.authorAt(h.index);
      if (a.contains(expectAuthor)) {
        ok = true;
        got = '${reader.titleAt(h.index)}-$a';
        break;
      }
    }
    if (!ok && hits.isNotEmpty) {
      got =
          '均属其他作者: ${reader.titleAt(hits.first.index)}-${reader.authorAt(hits.first.index)}';
    }
    if (!ok) miss++;
    print(
      '${ok ? "OK " : "MISS"} $q ($expectAuthor) ${ok ? "-> $got" : got}  [hits=${hits.length}]',
    );
  });
  print('\nMISS $miss / ${_queries.length}');
}
