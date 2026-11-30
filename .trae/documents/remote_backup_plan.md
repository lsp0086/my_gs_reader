# 远程备份功能方案（Cloudflare Worker + D1 + Flutter 客户端）

## Context

古诗阅读器（Flutter）已有本地收藏（sqlite 全量快照）与文件导出/导入。现要求：

1. 服务端：在你已建好的 Cloudflare D1 `user-asset-db`（users/assets 两表）之上，实现注册（含邮箱验证码）、登录、收藏同步。
2. 客户端：备份页右上角加"远程备份"入口，页内底栏切换 **服务器登录 / WebDAV** 两种通道。
3. 收藏同步只按条目存 **作品名 + 作者**（正文快照不进服务器），拉取时用内置语料库（poetry.pack，34 万+条）反查还原。
4. 加密与服务器交互代码集中放置，便于你后续 git 忽略（开源除交互外的逻辑）。
5. 邮件：集成 Resend 发 6 位验证码；未配置 API Key 时自动降级为"注册即成功、无需验证"。

## 总体架构

```
Flutter App ──HTTPS+JWT──> Cloudflare Worker（替换 hello world 的 src）
                              │ D1: users / assets(不动) / favorites(新) / email_codes(新)
                              └ Resend API（可选，发验证码）
Flutter App ──HTTPS+Basic──> WebDAV（坚果云等），上传口令加密(AES-GCM)的全量 JSON 备份
```

## 一、服务端：新建 `cloudflare/` 文件夹

纯 JS 单文件、无构建步骤，部署时把 `src/worker.js` 内容整体替换 hello world 项目的 `src/index.ts`（或 `index.js`）即可——纯 JS 语法是合法 TS，esbuild 转译无碍。

| 文件 | 内容 |
|---|---|
| `cloudflare/src/worker.js` | 全部 API（约 400 行）：路由、PBKDF2 密码哈希、HS256 JWT、Resend 发信、收藏 CRUD |
| `cloudflare/wrangler.toml` | 参考配置：`main = "src/worker.js"`、D1 binding `DB = user-asset-db`、`[vars] MAIL_FROM` |
| `cloudflare/schema.sql` | 增量建表脚本（D1 控制台执行一次） |
| `cloudflare/README.md` | 部署指南（替换源码 → 绑库 → secrets → schema → deploy → curl 冒烟） |

### schema.sql（users/assets 保持不动）

```sql
CREATE TABLE IF NOT EXISTS favorites (
  user_id   INTEGER NOT NULL,
  title     TEXT NOT NULL,
  author    TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, title, author)          -- 天然按 user_id 前缀查询、去重
);
CREATE TABLE IF NOT EXISTS email_codes (
  email TEXT PRIMARY KEY, code TEXT NOT NULL,
  expires_at INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0
);
ALTER TABLE users ADD COLUMN email_verified INTEGER NOT NULL DEFAULT 0;  -- 重复执行报错可忽略
```

### API（JSON，鉴权路由带 `Authorization: Bearer <jwt>`）

| 端点 | 说明 |
|---|---|
| `POST /api/register` | {email,password}；PBKDF2-SHA256(10 万次,16B 盐) 存哈希；已存在但未验证 → 重发验证码；配置了 RESEND_API_KEY 则发信并返回 `{ok,needVerify:true}`，否则 `{ok,needVerify:false}` |
| `POST /api/verify` | {email,code} 校验 email_codes（10 分钟有效、限 5 次尝试），置 email_verified=1 |
| `POST /api/login` | 校验哈希 → 签发 HS256 JWT（30 天）→ `{token,email,verified}` |
| `GET /api/me` | 校验 token，返回账号信息（客户端启动时验证 token 有效性） |
| `GET /api/favorites` | `{items:[{title,author,createdAt}]}` |
| `PUT /api/favorites` | {mode:"merge"\|"replace", items:[…]}；merge=INSERT OR IGNORE，replace=先清后插；D1 batch 分批（100/批）；单请求上限 5000 条，title≤200/author≤100 字符 |

安全细节：JWT 手写 HS256（WebCrypto，`JWT_SECRET` 用 `wrangler secret put`）；密码比较用逐字节异或常数时间比较；PBKDF2 迭代次数走 `[vars] PW_ITERATIONS`（默认 100000，免费版若触 CPU 限制可降 30000）；验证码仅 dev 环境打印到控制台方便本地测试。

## 二、客户端：新建 `lib/remote/`（整体为"交互+加密"私有代码）

| 文件 | 职责 |
|---|---|
| `remote_backup_page.dart` | 新页面：InkPageScaffold，底栏 SegmentedButton 切"服务器登录/WebDAV"两面板 |
| `account_api.dart` | 服务器 API 客户端（http 包，Bearer，15s 超时）；baseUrl/邮箱/token 存 SharedPreferences |
| `webdav_client.dart` | 极简 WebDAV（复用 http 包）：PUT/GET/MKCOL/PROPFIND + Basic 认证，路径规整 |
| `backup_crypto.dart` | 口令加密：PBKDF2-HMAC-SHA256(15 万次) → AES-GCM；输出 `{v,kdf,iter,salt,nonce,ct}` base64 JSON（`cryptography` 纯 Dart 包，不碰现有 native/gs_crypto） |
| `favorite_sync.dart` | 双向映射：push = 本地收藏 → [{title,author}]；pull = 远程条目 → 用 GspkReader 建 (title,author)→index 索引反查 → `readPoem()` 还原全量 → `FavoritesService.add()`；未命中语料计数提示 |

**服务器面板 UI**：未登录 → 服务器地址（记住，填 workers.dev 域名）+ 邮箱 + 密码 + 登录/注册；注册后按 `needVerify` 展示 6 位验证码输入 + 验证按钮。已登录 → 显示账号、上传收藏（合并/覆盖二选一）、拉取合并、退出登录。
**WebDAV 面板 UI**：地址（提示坚果云 dav.jianguoyun.com/dav/）+ 账号 + 应用密码 + 加密口令（留空=明文）；备份到云端 / 从云端恢复（恢复走解密 + 现有 `FavoritesService.importMerge` 合并去重）。

改动已有文件（仅 3 处）：

- `lib/pages/settings/backup_page.dart`：`InkPageScaffold` 传 `trailing`（云图标按钮）push RemoteBackupPage —— 开源时删这几行即可（唯一 seam）。
- `pubspec.yaml`：dependencies 加 `cryptography: ^2.7.0`。
- `.gitignore`：加 `/cloudflare/` 与 `/lib/remote/`（仓库尚未 git init，条目先备好；README 说明开源策略：忽略后开源版删 backup_page 的 seam 引用即编译干净）。

## 三、部署指南（cloudflare/README.md，按 hello world 项目覆盖式部署）

1. D1 控制台执行 `schema.sql`。
2. 用 `src/worker.js` 内容替换 hello world 项目 `src/index.ts`；wrangler.toml 确认 `[[d1_databases]]` binding=`DB`、database_name=`user-asset-db`、database_id 为你的库 id。
3. `npx wrangler secret put JWT_SECRET`（随机长字符串）；要发邮件再 `put RESEND_API_KEY`，并在 `[vars]` 配 `MAIL_FROM`（Resend 验证域名，或测试用 onboarding@resend.dev 仅能发给自己）。
4. `npx wrangler deploy` → 得到 `https://xxx.workers.dev`。
5. curl 冒烟：register → verify → login → PUT/GET favorites。
6. 客户端"服务器地址"填该域名。

## 四、验证

- **服务端**：`npx wrangler dev`（本地 D1 模拟 + .dev.vars 提供 JWT_SECRET）→ curl 全流程；验证码在 dev 控制台打印。
- **客户端单测**：新增 `test/remote_test.dart`（纯 Dart）：backup_crypto 加解密往返+错口令失败、webdav 路径规整与 MockClient 请求断言。
- **端到端**：`flutter run -d macos` → 备份页右上角入口 → 底栏切换 → 注册/验证码/登录 → 上传（D1 控制台核对 favorites 行）→ 拉取合并 → WebDAV 真实账号备份/恢复（含加密口令错误路径）。
