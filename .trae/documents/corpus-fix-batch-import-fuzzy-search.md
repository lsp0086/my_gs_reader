# 语料修复 + 批量对比导入收藏 + 模糊搜索

## Context（为什么做）

用户反馈四类问题：
1. **重复未清**：搜《雪梅》出现 3+ 首相同的卢梅坡诗。根因已探明：
   - `宋诗/雪梅.json`（卢梅坡，带 notes，其一）
   - `蒙学/雪梅.json`（author="（宋）卢梅坡"，同正文无 notes）
   - `全唐诗/梅花-卢梅坡.json`（异题同文，"阁笔费平章"）
   - `蒙学/雪梅-卢梅坡.json`（实为**其二**"有梅无雪不精神"，但 JSON 无 title 只有 chapter/subchapter，打包器只取 chapter → App 里也显示《雪梅》）
   - 打包器去重键 = normalize(title+author+body)：作者带"（宋）"前缀、异题同文都会漏过。
2. **重名诗无副标题**：贺新郎-辛弃疾×26、浣溪沙-李清照×5、六州歌头×26、青玉案跨作者 30+，"一搜一大堆"分不清。知名词牌作品缺副题：青玉案·元夕、卜算子·黄州定慧院寓居作、贺新郎·甚矣吾衰矣、钗头凤·世情薄/红酥手、浣溪沙·闺情、六州歌头·少年侠气、临终歌（李白，现名《临路歌》）等。蒙学目录还有 114 个 author="（宋）×××" 格式文件、60 个有 chapter+subchapter 却无 title 的文件。
3. **清单缺诗**：王复秀才所居双桧二首（苏轼"凛然相对敢相欺……世间惟有蛰龙知"）全库缺失需新增。其余清单诗均在库（含 题龙阳县青草湖=唐珙《过洞庭》，author=唐温如 同一人）。
4. **需要新功能**：设置 → 我的 → 收藏之下加「批量导入收藏」——粘贴"标题 作者"多行清单，模糊匹配语料、逐行展示候选（对比）、批量加入收藏；主搜索零命中时也要模糊查找。

## 执行顺序

```
阶段0 手工语料修复（新增2首/删3个重复/改名1首）
阶段1 corpus_tool 新增 subtitle 命令（dry-run → 实跑）
阶段2 dedup --delete 收敛 → 重新打包 poetry.pack
阶段3 lib/data/text_sim.dart + lib/data/poem_matcher.dart（纯逻辑 + 单测）
阶段4 batch_import_page.dart + settings_tab 入口
阶段5 SearchService 模糊回退（poetry_tab 文案小改）
阶段6 dart analyze / flutter test / 手测
```

## 阶段 0：手工语料修复（小清单，直接文件操作）

**新增**（notes 风格参照库内现有：赏析 + 字词注释 + 来源）：
1. `宋诗/王复秀才所居双桧二首 其一-苏轼.json` — "凛然相对敢相欺，直干凌空未要奇。/ 根到九泉无曲处，世间惟有蛰龙知。"（notes：乌台诗案"蛰龙"典故等）
2. `宋诗/雪梅 其二-卢梅坡.json` — "有梅无雪不精神，有雪无诗俗了人。/ 日暮诗成天又雪，与梅并作十分春。"（蒙学版"井作"为"并"之讹，用正字）

**删除**（其一正文重复，保留带 notes 的 宋诗/雪梅.json）：
- `蒙学/雪梅.json`、`蒙学/雪梅-卢梅坡.json`、`全唐诗/梅花-卢梅坡.json`

**改题改名**：`全唐诗/临路歌.json` → title="临终歌"，文件名 `临终歌-李白.json`（git mv；`全唐诗/临终歌.json` 是邹梦遇另一首，不动）。

**不动**：`全唐诗/题龙阳县青草湖.json`（author=唐温如；匹配层用别名表）。

## 阶段 1：corpus_tool.dart 新增 `subtitle` 命令

```
dart run tool/corpus_tool.dart subtitle [--root chinese-poetry] [--dry-run] [--out subtitle_report.txt] [--no-auto]
```

1. **精选副标题表** `kSubtitleOverrides`：`[(归一化作者, 归一化首句前缀, 新标题)]`：
   - ('辛弃疾','东风夜放花千树','青玉案·元夕')、('贺铸','少年侠气','六州歌头·少年侠气')、
     ('苏轼','缺月挂疏桐','卜算子·黄州定慧院寓居作')、('辛弃疾','甚矣吾衰矣','贺新郎·甚矣吾衰矣')、
     ('唐婉','世情薄','钗头凤·世情薄')、('陆游','红酥手','钗头凤·红酥手')、
     ('李清照','绣面芙蓉一笑开','浣溪沙·闺情')（=浣溪沙-李清照-5.json，已在库）、
     ('李白','大鹏飞兮振八裔','临终歌')（阶段0已改名，此处幂等校验）
   - 定位：作者归一化相等或互为后缀；首句 `_cleanNorm` 后 startsWith。命中 ≥2 报冲突人工处理，=0 报未找到。
   - 写回**无条件写显式 title 字段**（覆盖 rhythmic/chapter 回退链），原字段保留；`_writeJson` 2 空格缩进；title 已等于目标则跳过（幂等）。
2. **自动规则**（--no-auto 关闭）：分组键 `集合\x1f_cleanNorm(title)\x1f_cleanNorm(author)`（title 走 _parsePoem 回退链），同组 ≥2 → 每条 `title = '原title·' + 首个非空段去标点前 ≤7 字`（runes 操作防切坏多字节）。覆盖 贺新郎-辛弃疾×26、浣溪沙-李清照×5 等。
3. **蒙学两 pass**（仅 蒙学/ 目录）：
   - pass-A：author 匹配 `^（[^（）]{1,3}）` → 剥前缀（114 个；不全库做，防误伤"范静妻沈氏（沈满愿）"类）。
   - pass-B：无 title 且有 chapter+subchapter（60 个）→ `title = '$chapter $subchapter'`（如"雪梅 其二"）。
4. **报告**：精选表命中/冲突/未找到、自动组明细（旧题→新题）、蒙学改动、汇总计数。

复用：`_scanJson`、`_writeJson`、`_parsePoem`、`_cleanNorm`、`S2T.fromMapText('assets/s2t_map.txt')`。

## 阶段 2：去重收敛与重打包

```bash
dart run tool/corpus_tool.dart dedup --dry-run    # 审阅报告，雪梅三件套应已消失
dart run tool/corpus_tool.dart dedup --delete
dart run tool/poetry_pack/pack.dart               # 重打包 assets/poetry.pack（自校验）
```

预期条数变化：宋诗 +2、全唐诗 +1（临终歌-李白）/ −1（梅花-卢梅坡）、蒙学 −2、重复收敛若干。

## 阶段 3：lib/data/text_sim.dart + lib/data/poem_matcher.dart（新）

**text_sim.dart**：
- `double runeSimilarity(String a, String b)` — Levenshtein 相似度（与 corpus_tool `_runeSimilarity` 同实现，工具端不 import lib/，各自保留）。
- `String flattenForMatch(String s)` — 去空白与间隔号（·・•）、全角空格。

**poem_matcher.dart**（纯逻辑可单测）：
- `parseLines(input)`：逐行；tab / ≥2连续空格 / ／—－| 分隔；单空格取末段（≤5字、无间隔号）为作者；无空格含·时仅当·后段精确命中作者集合才拆分；匹配失败降级整行为标题；去《》引号。
- `matchOne`：qTitle = s2t.normalize(flatten)；标题含·拆 词牌/副题 分段比（brandScore exact 1.0 > 前缀 0.9 > 包含 0.85 > levenshtein×0.85）；作者项：相等/别名 1.0、一方空 0.5、不同 0，双方剥 `（…）` 前缀；`score = title×0.85 + author×0.15`。
  - **性能关键**：有作者行先走 `reader.authorIndex`（几十条内算分）；无作者行才全标题遍历 `meta.normTitles + titleUtf16Prefix`（**末条边界 end = normTitles.length**），prefilter 长度差与首字。
  - 别名表 `kAuthorAliases = {'唐温如':'唐珙'}`。
  - 状态：top1.titleScore≥0.9 且领先 ≥0.15（或 top2 弱）→ autoSelected；score≥0.55 → ambiguous/lowScore；否则 notFound。
- `matchAll`：`Isolate.run`（ParsedMeta 与 S2T 均为纯数据可拷贝发送；worker 不触碰 GspkReader 文件句柄），失败回退主 isolate。30 行 × 5 万条 ≈ 数百 ms，必须 isolate。
- 首句预览由 UI 侧对选中候选 `reader.readPoem(index)` 取（~30 次，<100ms）。

## 阶段 4：批量导入 UI

- **新** `lib/pages/settings/batch_import_page.dart`：InkPageScaffold("批量导入收藏")；状态机 idle → matching(Isolate.run, spinner) → done。
  - 输入区：多行 TextField（hint"每行一首：标题 作者，如：青玉案·元夕 辛弃疾"）+ 开始匹配按钮。
  - 结果列表 `_ImportRowCard`：状态标识（已收藏/高置信默认勾选/多候选展开 radio/低分黄警/未找到红字）+ 原文行 + 选中候选 标题·作者·集合·相似度% + 首句预览。
  - 已收藏判定：`FavoriteEntry.keyOf(collection,title,author)` → `favorites.isFavorite(key)`。
  - 底部"导入所选 (n)" → 逐个 `favorites.add(reader.readPoem(index))`（add 幂等去重）→ toast 汇总 → pop。
- **改** `lib/pages/settings/settings_tab.dart`："我的"区收藏行下方加 InkSettingsRow(icon: Icons.playlist_add, '批量导入收藏')。
- 视觉复用 InkColors / kSerifFallback / _BackupCard 卡片风格。

## 阶段 5：主搜索模糊回退

- `lib/data/search_service.dart`：`SearchHit` 加 `isFuzzy` 字段（默认 false）；quickSearch 末尾零命中且 norm≥2 字 → `_fuzzyTitleSearch(norm, limit: 12)`（全标题相似度 ≥0.60 取 top12，降序；复用 runeSimilarity 与 normTitles 切片；单次 10–30ms 主 isolate 可接受）。
- `lib/pages/poetry/poetry_tab.dart`：quick 结果 header 有 fuzzy 命中时文案"n 条模糊匹配结果"；空态补一句提示。列表渲染零改动。

## 阶段 6：测试与验证

**新单测**：
- `test/poem_matcher_test.dart`：仿 gspk_pack_reader_test 用小 pack fixture；覆盖 词牌·副题、无副题同牌唯一、别名（唐温如）、无作者行、错字模糊、notFound、parseLines 各分隔符。
- `test/search_fuzzy_test.dart`：'青玉安' 零子串 → fuzzy 命中且 isFuzzy；'青'（1字）不触发。

**命令序列**：
```bash
dart run tool/corpus_tool.dart subtitle --dry-run && dart run tool/corpus_tool.dart subtitle
dart run tool/corpus_tool.dart dedup --dry-run   && dart run tool/corpus_tool.dart dedup --delete
dart run tool/poetry_pack/pack.dart
dart analyze && flutter test
flutter run -d macos   # 手测
```

**手测清单**：
1. 搜"雪梅"→ 仅 宋诗版（带注）+ 雪梅 其二；搜"青玉安"→ 模糊命中《青玉案·元夕》。
2. 搜"临终歌"→ 李白 + 邹梦遇两首；搜"闺情"→《浣溪沙·闺情》。
3. 批量导入粘贴用户清单 → 知名词自动选中（临终歌/雪梅应多候选供选）；导入后计数 +n；重导同清单 → 全部"已收藏"、导入 0。
4. 收藏页逐篇正文/notes 完整；导出→导入往返不丢。

## 边界情况

1. normTitles 切片末条边界（matcher 与 fuzzy 两处都要 `end = i+1<len ? prefix[i+1] : normTitles.length`）。
2. 间隔号三形 `·`(U+00B7)/`・`(U+30FB)/`•`：评分前 flatten；语料写回保留原字形（S2T 等长变换约束）。
3. 语料改题后旧收藏 key 变化（临路歌→临终歌）会视为新条目——预期行为。
4. subtitle 幂等：title 已含目标副题即跳过；精选表冲突不自动选；自动副题撞名报告标注。
5. Uint16 titleLens 上限 65535，副题后标题最长 ~30 字，安全。

## 关键文件

- tool/corpus_tool.dart — 新增 subtitle 命令（精选表+自动规则+蒙学两 pass）
- lib/data/text_sim.dart（新）、lib/data/poem_matcher.dart（新）
- lib/data/search_service.dart — 模糊回退
- lib/pages/settings/batch_import_page.dart（新）、lib/pages/settings/settings_tab.dart — 入口
- lib/pages/poetry/poetry_tab.dart — 文案小改
- test/poem_matcher_test.dart（新）、test/search_fuzzy_test.dart（新）
- chinese-poetry/ — 阶段0 手工修复 + 阶段1/2 批量改写；assets/poetry.pack 重打包
