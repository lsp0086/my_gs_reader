/// 文本相似度与匹配预处理（poem_matcher / search_service 共用）。
library;

/// rune 级 Levenshtein 相似度：1 - dist/maxLen。
/// 长度差超过较长串 50% 时提前返回 0（省计算；标题级短串需宽松于长文）。
double runeSimilarity(String a, String b) {
  final la = a.length, lb = b.length;
  if (la == 0 || lb == 0) return 0;
  if (a == b) return 1;
  final longer = la > lb ? la : lb;
  if ((la - lb).abs() > longer * 0.5) return 0;
  var prev = List<int>.filled(lb + 1, 0);
  var curr = List<int>.filled(lb + 1, 0);
  for (var j = 0; j <= lb; j++) {
    prev[j] = j;
  }
  for (var i = 1; i <= la; i++) {
    curr[0] = i;
    final ca = a.codeUnitAt(i - 1);
    for (var j = 1; j <= lb; j++) {
      final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
      curr[j] = prev[j] + 1;
      if (curr[j] > curr[j - 1] + 1) curr[j] = curr[j - 1] + 1;
      if (curr[j] > prev[j - 1] + cost) curr[j] = prev[j - 1] + cost;
    }
    final t = prev;
    prev = curr;
    curr = t;
  }
  return 1 - prev[lb] / longer;
}

/// 间隔号（三形）：·(U+00B7) ・(U+30FB) •(U+2022) ‧(U+2027)。
final RegExp kTitleSepRe = RegExp('[·\u30FB\u2022\u2027]');

/// 匹配预处理：去全部空白（含全角空格）与间隔号。
String flattenForMatch(String s) =>
    s.replaceAll(RegExp(r'[\s·・•‧]'), '');

/// 剥作者名中的朝代括号前缀（语料残留，如「（宋）卢梅坡」→「卢梅坡」）。
String stripAuthorParen(String s) =>
    s.replaceFirst(RegExp(r'^（[^（）]{0,4}）'), '');
