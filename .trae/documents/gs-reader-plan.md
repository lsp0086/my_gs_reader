# gs_reader — 古诗搜索阅读器实施计划

## Context

仓库 `/Users/mir002/liuyang/my_gs_reader` 目前只有一个原始数据目录 `chinese-poetry/`（1.4GB、14 个集合、37 万个 JSON）。目标是从零搭建一个 Flutter 古诗搜索阅读器：

- **固定 9:16 竖屏**；桌面端全屏时内容居中、两侧留黑（letterbox）；移动端优先、macOS 兼容
- **底栏 2 个 tab**：诗文 / 设置；设置页含 收藏、备份、API 接入 三个入口
- **API 接入** = 配置 OpenAI 兼容 LLM（baseUrl/key/model），详情页调用做诗词解析/翻译
- **简约水墨风自定义 UI**，不使用 Flutter 默认 Material 样式
- **核心诉求**：把语料最大程度压缩成单个二进制资源（`poetry.pack`），随每次构建动态置入 app

### 已量化的数据事实
| 指标 | 值 |
|---|---|
| 原始 | 1.4GB / 371,154 个 JSON（95% 是文件块+JSON 语法开销） |
| md5(collection\|title\|author\|paragraphs) 去重后 | **345,443 条** |
| 纯文本量（题+作者+正文） | **~71MB UTF-8** |
| 语料特征 | 简繁混排（全唐诗繁体、宋词简体）→ 搜索需 s2t/t2s 双向展开 |

### 已核实的两个数据坑（packer 必须处理）
1. `宋词/` 混有 1 个作者档案 `author.song.json` → **排除 `author.*.json`**
2. `五代诗词/` 为嵌套子目录（`nantang/`、`huajianji/`），标题用 `rhythmic` 字段，且带 `notes[]` 注释 → **递归扫描、title fallback：title ?? rhythmic ?? 文件名**；notes 追加进正文 blob（`\x01` 哨兵分隔），详情页可展示注释

## 架构

### 数据管线（核心）：GSPK 自定义二进制格式 + 构建期打包
```
tool/poetry_pack/pack.dart   # Dart CLI，构建前运行：dart run tool/poetry_pack/pack.dart
assets/poetry.pack           # 产物（gitignore），pubspec assets 声明 → 每次编译置入
assets/s2t_map.txt           # 繁→简单字映射（~2600 对，源自 OpenCC TSCharacters 单字一对一子集）
```
- **meta 块**（zlib-9，启动时解压进内存 ~14MB）：集合表(14 项)、作者 intern 表、标题原文 blob + 标题 s2t 归一化 blob（**单字映射等长 → 两 blob 共享同一套 offset/len**）、per-item 记录（collectionId u8 + titleOff/len + authorId u32 + textOff u32 + textLen u24 ≈ 18B/条）
- **正文 blob**：paragraphs 以 `\n` join 拼接 → 256KB 分 chunk → 每块独立 zlib-9（dart:io 内建，**零原生依赖**）→ chunk 偏移索引 → 详情页按需解压 1-2 chunk
- **自校验**：写完重读随机 1000 条 round-trip 断言 + 全文流 md5 + 各集合计数/体积报告
- 体积估算 **35-45MB**（对 APK/AAB/iOS 均安全，AAB base 上限 200MB）

### 运行时
- `lib/data/gspk_reader.dart`：主 isolate `rootBundle.load` → `Isolate.run` 解析 meta（记录用 Uint32List 扁平存储）；`itemAt / itemsOfCollection / readText`（chunk LRU 32）
- `lib/data/search_service.dart`：标题/作者即时搜索（扫归一化 blob + s2t/t2s 查询双向展开）；全文搜索 debounce 300ms → isolate 按 chunk 解压扫描（~100-300ms 可接受）
- 收藏：独立 sqlite（`sqlite3` + `sqlite3_flutter_libs` 裸 SQL），**存全量快照**（collection/title/author/paragraphs JSON），重打包不丢
- 备份：导出/导入 JSON；桌面 `file_selector.getSaveLocation`，移动端写文档目录 + `share_plus` 分享；导入统一 `openFile`
- 设置：shared_preferences；LLM：`http` POST `{base}/chat/completions` 非流式，输出 注释/翻译/赏析 三段
- 窗口：移动端 `SystemChrome.setPreferredOrientations(portraitUp)`；桌面 `window_manager.setMinimumSize + setAspectRatio(9/16)`；UI 层 letterbox 兜底：黑底 + `Center(AspectRatio(9/16))`

### UI（全自绘，Material 仅作底）
- 主题 `lib/theme/ink_theme.dart`：纸色 `#F7F4EC`、墨色 `#2B2B2B`、朱砂 `#B03A2E`；正文 serif（Songti SC）；细分割线、大留白
- 底栏：自绘墨线风格 2 tab（禁用 BottomNavigationBar）
- 诗文 tab：顶部搜索框 + 14 集合水墨卡片入口 + 随机一首；集合页 `ListView.builder` 惰性构建；详情页大字 serif 居中 + 收藏（朱砂实心/空心）+ 诗词解析入口
- 设置 tab：收藏 / 备份 / API 接入 三入口 + 关于

## 里程碑

| # | 内容 | 关键文件 |
|---|---|---|
| M0 | 脚手架 | `flutter create --project-name gs_reader --platforms android,ios,macos .`（非空目录官方支持）；pubspec 依赖+assets 占位；letterbox 壳 + 自绘底栏跑通；`.gitignore` 加 `assets/poetry.pack` |
| M1 | 打包管线 | `tool/poetry_pack/models.dart`、`s2t.dart`、`pack.dart`；`test/packer_test.dart` 小样本断言 |
| M2 | Reader+数据层 | `lib/data/gspk_reader.dart`、`search_service.dart`、`poetry_repository.dart`；`test/gspk_reader_test.dart`（跨 chunk、繁简互查） |
| M3 | 诗文 UI | `lib/pages/home_page.dart`、`collection_page.dart`、`poem_detail_page.dart`、`lib/widgets/*` |
| M4 | 设置/收藏/备份/API | `lib/pages/settings_page.dart`、`favorites_page.dart`、`api_settings_page.dart`、`backup_page.dart`、`lib/services/favorites_db.dart`、`backup_service.dart`、`llm_service.dart`；**macOS Debug/Release entitlements 加 `com.apple.security.network.client`** |
| M5 | 收尾 | window_manager 接入、启动 loading、空/错态、图标、analyze 清零 |

## 依赖（零 FFI、零原生编译）
provider ^6.1.2 / http ^1.2.2 / shared_preferences ^2.3.4 / sqlite3 ^2.5.0 / sqlite3_flutter_libs ^0.5.26 / path_provider ^2.1.5 / file_selector ^1.0.3 / window_manager ^0.4.3 / share_plus ^10.1.2

## 关键坑位
1. `flutter create .` 非空目录是官方支持用法，`chinese-poetry/` 不受影响
2. pack 为生成物，**构建前必须先跑 packer**（缺失时 build 报错属预期护栏）；README 记一行命令
3. macOS 沙箱默认无 network client entitlement，不加则 http 被静默拦截
4. isolate 解析 meta：主 isolate load 后传 bytes 给 `Isolate.run`，避免子 isolate 走 platform channel
5. s2t 用自建单字映射双向复用，不引 native OpenCC；Android 无系统宋体，v1 接受默认字体

## 验证
- Packer：345,443 条计数核对、14 集合计数、1000 条 round-trip、体积报告、幂等重跑
- 单测：reader 定位/跨 chunk/繁简互查；favorites CRUD；backup round-trip
- `flutter analyze` 零 error
- 手动：macOS（letterbox 保持、备份导出导入、API 联网/断网错误态）；Android 模拟器+真机（竖屏锁、冷启动 <2s、全文搜索 <500ms、收藏持久化）
