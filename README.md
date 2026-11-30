# 古诗阅读器（gs_reader）

固定 9:16 竖屏、简约水墨风的古诗搜索阅读器。桌面端（macOS / Windows / Linux）
全屏时内容居中、两侧留黑；底栏 2 个 tab（诗文 / 设置）；设置页提供收藏、备份与
LLM API 接入。移动端（Android / iOS）竖屏满屏。

## 语料打包（构建前必跑一次）

`chinese-poetry/` 下 14 个集合、约 37 万个 JSON 会被去重、归一化并压缩为单个
GSPK 二进制资源 `assets/poetry.pack`（当前 ~43.5MB，34.5 万篇），
经 pubspec 声明随每次编译置入应用：

```bash
dart run tool/poetry_pack/pack.dart            # --in/--out/--sample 可调
```

- 打包器自动处理：`author.*.json` 排除、数组格式文件、嵌套目录（五代诗词）、
  `rhythmic/chapter` 标题回退、注释（notes）合并、空条目跳过
- 自校验：全文流 md5 + 随机抽样 round-trip，失败即退出非零

> 语料本体 1.4GB / 37 万文件不入库；产物 `assets/poetry.pack`（~45MB）**已提交入库**
> 供 CI 直接编译。语料变更后重新生成并提交新包即可（GitHub 单文件上限 100MB）。

## 本地一键构建

```bash
scripts/build_macos.command       # 编译 macOS Release：产物拷到 dist/ 后启动，并清理 build/
scripts/build_ios.command         # 编译 iOS Release 并安装到已连接的 iPhone，装机后清理 build/
scripts/build_ios.command <设备ID>  # 指定设备（flutter devices 可查）
```

> 两个脚本构建成功后都会 `rm -rf build/` 释放空间，代价是每次全量重新编译；
> macOS 产物保留在 `dist/`（已 gitignore）。

iOS 脚本要求 Xcode 已登录签名（工程已配 `DEVELOPMENT_TEAM`），首次安装后需在
手机上信任开发者证书；也可以改用 `flutter run --release -d <设备>` 直接跑。

## GitHub Actions

`.github/workflows/build.yml`：一个 workflow 编译全平台产物（push / PR / 手动触发）：

| Job | 环境 | 产物（Actions 页面下载） |
| --- | --- | --- |
| test | ubuntu | `flutter test` 单测 |
| macOS Release | macos-latest | `.app` 压缩包（首次打开需 `xattr -dr com.apple.quarantine <app>` 去隔离） |
| iOS Release | macos-latest | 免签名 `.ipa`（Apple Configurator / AltStore 等侧载） |
| Android Release | ubuntu-latest | `app-release.apk`（debug 签名，可直接侧载安装） |
| Linux Release | ubuntu-latest | `bundle/` 目录（解压后运行 `bundle/gs_reader`） |
| Windows Release | windows-latest | `Release/` 目录（含 `gs_reader.exe` 与 `gs_crypto.dll`） |

Android 各 ABI 的 `libgs_crypto.so`（NDK 交叉编译）与 Windows 的 `gs_crypto.dll`、
Linux 的 `libgs_crypto.so` 均由 CI 在构建前从私有 native 源码编译并置入对应位置。

### 私有仓库（native 源码 + 部署配置）

内嵌 GSPK 主密钥的 native C 源码、真实服务端地址（`server_config.dart`）、本地密钥
（`.dev.vars`）不放本仓库，统一放在相邻的**私有仓库**（GitHub private）中：

    ../my_gs_reader-private/          native/、server_config.dart、.dev.vars

换机器 / 重新克隆本仓库后，一次性关联：

```bash
scripts/link_private.sh           # 建 native、server_config.dart、.dev.vars 三个软链
bash native/build.sh              # 构建 host 端动态库（打包器 / flutter test 用）
```

CI 用仓库 Secret `PRIVATE_REPO_TOKEN`（对私有仓库 `contents:read` 的 fine-grained PAT）
`git clone` 拉取后参与构建；私有仓库名固定为 `<用户名>/my_gs_reader-private`（workflow 按
`github.repository_owner` 推导）。**维护私有代码 = 在私有仓库正常 commit/push**，本仓库无
感知，下次 CI 自动生效。

CI 另需仓库 Secret `SERVER_BASE_URL`（远程备份服务端地址，即私有仓库 `server_config.dart`
里 `kServerBaseUrl` 的值）。workflow 构建时用它生成 `server_config.dart`，**产物的远程
登录 / 备份才能用**；未配置时退回公开模板 `server_config.example.dart`（占位假域名，
可编译但登录必然 15s 超时，日志有 warning）。本地开发不受影响（本地用软链的真实文件）。

## 开发运行

```bash
flutter pub get
dart run tool/poetry_pack/pack.dart   # 首次或语料变更后
flutter run -d macos                  # 或 android / ios / windows / linux
flutter test                          # 单测：pack↔reader 往返、繁简互查、收藏/备份
```

> Windows / Linux 目标需在对应平台构建（Windows 需 VS 工具链，Linux 需 GTK/ninja）。

## 结构

```
chinese-poetry/          原始语料（不入包）
tool/poetry_pack/        GSPK 打包器（构建期运行）
assets/poetry.pack       生成的语料包（已入库，CI 依赖）
lib/data/                GSPK 读取器、搜索（繁简互查）、仓库层
lib/services/            收藏（sqlite 快照）、备份、LLM 解析、设置
lib/pages/ lib/widgets/  水墨风自绘 UI
```
