# user-asset Worker 部署指南

为古诗阅读器提供：注册（MailSend 邮箱验证码）/ 登录 / 收藏同步。
数据库是你已建好的 D1 `user-asset-db`（users / assets 两表，本方案只新增表和列，不动旧表）。

> 本文件夹（含本 README）与 `lib/remote/` 同属"服务器交互 + 加密"代码，开源时一并忽略。
>
> **当前线上状态**（2026-11-27）：Worker 已部署为 `auth-asset-api.641237370.workers.dev`；
> `*.workers.dev` 大陆被墙，已注册域名 `my-gscd.de5.net`（Cloudflare 接管），待绑自定义域
> `api.my-gscd.de5.net` 后用新域名访问。发信走 MailSend SMTP（Worker 原生
> `cloudflare:sockets` STARTTLS 实现，2026-11-27 实测发信成功）。

## 0. 前置

- Node.js ≥ 18，`npm i -g wrangler` 或直接用 `npx wrangler`。
- `npx wrangler login` 完成授权。
- `npx wrangler d1 list` 记下 `user-asset-db` 的 database_id。

## 1. 执行增量 schema

在 Cloudflare 控制台 → Storage & Databases → D1 → user-asset-db → Console，
粘贴 `schema.sql` 内容执行（`ALTER TABLE` 若报 duplicate column 说明已执行过，忽略）。
或命令行：

```bash
npx wrangler d1 execute user-asset-db --remote --file=schema.sql
```

## 2. 覆盖 hello world 项目

1. 用 `src/worker.js` 的内容**整体替换** hello world 项目的 `src/index.ts`（或 `src/index.js`）。
2. 在 hello world 项目根的 `wrangler.toml`（新版模板可能是 `wrangler.jsonc`）确认/合并：

   TOML 写法：

   ```toml
   [[d1_databases]]
   binding = "DB"
   database_name = "user-asset-db"
   database_id = "<你的 database_id>"

   [vars]
   MAIL_FROM = "古诗阅读器 <send@send.my-gscd.de5.net>"
   PW_ITERATIONS = "100000"
   ```

   JSONC 写法：

   ```jsonc
   {
     "d1_databases": [
       { "binding": "DB", "database_name": "user-asset-db", "database_id": "<你的 database_id>" }
     ],
     "vars": { "MAIL_FROM": "古诗阅读器 <send@send.my-gscd.de5.net>", "PW_ITERATIONS": "100000" }
   }
   ```

   关键点：binding 必须叫 `DB`（worker 代码里用 `env.DB`）。

## 3. 配置 secrets

```bash
# 必配：登录令牌签名密钥（随便一长串随机字符，别用示例值）
npx wrangler secret put JWT_SECRET

# 发信通道（MailSend 主通道；Brevo/Resend 兜底，见第 4 节）
npx wrangler secret put SMTP_USER
npx wrangler secret put SMTP_PASS
```

> 如果 hello world 项目是 TS 模板且自带 `worker-configuration.d.ts` / 类型检查报
> env.DB 类型缺失，直接忽略——`wrangler deploy` 用 esbuild 转译，不做类型检查。

## 4. 邮件通道（主通道 MailSend；Brevo/Resend 兜底）

### 为什么是 MailSend + Worker 原生 SMTP

- Cloudflare Workers **不能连"只能收不能发"以外的东西，但支持 `cloudflare:sockets`
  原生 TCP**——经实测（2026-11-27）完整跑通 `relay.mailsenpai.com:2525`
  的 STARTTLS → AUTH LOGIN → 发信（`250 2.6.0 message received`）。
- 因此**无需桥服务、无需第二个部署**，全部逻辑在 `worker.js` 的
  `sendViaSmtp()`（约 100 行）：明文连接 → banner → EHLO → STARTTLS →
  `socket.startTls()` 升级 → EHLO → AUTH LOGIN → MAIL/RCPT/DATA → QUIT。
- MailSend 域名邮箱已配好 DNS：`send.my-gscd.de5.net` CNAME + SPF + DMARC
  （在 Cloudflare 控制台 DNS 页，DNS only）。

### 配置（Worker 控制台 → 设置 → 变量和机密）

| 类型 | 名称 | 值（2026-11-27 实测可用） |
|---|---|---|
| 密钥 Secret | `SMTP_USER` | `relay1578@relay.mailsenpai.com` |
| 密钥 Secret | `SMTP_PASS` | SMTP 专用密码（MailSend 后台 Connection 一节的 Password，**不是** `msp_` API key；密码错误超限会封 IP 数十分钟，别反复试错） |
| 变量 Text | `MAIL_FROM` | `古诗阅读器 <send@send.my-gscd.de5.net>` |
| 变量 Text | `SMTP_HOST` | `relay.mailsenpai.com`（默认值，可省） |
| 变量 Text | `SMTP_PORT` | `2525`（默认值，可省） |
| 变量 Text | `EHLO_DOMAIN` | `my-gscd.de5.net`（默认值，可省） |

优先级：`SMTP_USER/SMTP_PASS`（MailSend）→ `BREVO_API_KEY` → `RESEND_API_KEY`
→ 均未配则注册免验证。Brevo/Resend 实现在 `sendViaBrevo` / `sendViaResend`。

> 换其他 SMTP 服务商只需改 `SMTP_HOST/PORT`（如 Mailjet `in-v3.mailjet.com:587`、
> SMTP2GO `mail.smtp2go.com:2525`），协议流程不变。

### 真实发信冒烟

```bash
BASE=https://api.my-gscd.de5.net   # 待自定义域生效后

curl -s -X POST $BASE/api/register -H 'Content-Type: application/json' \
  -d '{"email":"收件邮箱@qq.com","password":"secret66"}'
```

返回 `{"needVerify":true}` 且收件箱出现 6 位验证码即打通；QQ 邮箱没收到先翻垃圾箱。

## 5. 部署与冒烟测试（网页控制台部署版）

网页编辑器方式：删除默认代码 → 粘贴 `src/worker.js` 全文 → 右上角部署；
变量/密钥/绑定按第 2/3/4 节在 **设置 → Variables/Secrets/Bindings** 配齐。

```bash
BASE=https://api.my-gscd.de5.net   # 自定义域生效后用这个

# 注册（配了 SMTP_USER 后返回 needVerify:true，验证码发到邮箱）
curl -s -X POST $BASE/api/register -H 'Content-Type: application/json' \
  -d '{"email":"641237370@qq.com","password":"gs-reader-2026"}'

# 登录，取 token
TOKEN=$(curl -s -X POST $BASE/api/login -H 'Content-Type: application/json' \
  -d '{"email":"me@example.com","password":"secret66"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')

# 上传收藏（merge / replace）
curl -s -X PUT $BASE/api/favorites -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"mode":"merge","items":[{"title":"静夜思","author":"李白"}]}'

# 拉取
curl -s $BASE/api/favorites -H "Authorization: Bearer $TOKEN"
```

## 6. 绑定自定义域名（大陆访问必需）

`*.workers.dev` 在大陆被墙（DNS 污染 + SNI 阻断，2026-11-26 实测）。域名
`my-gscd.de5.net` 已注册并接入 Cloudflare（主域解析 104.21.4.127 正常）。
**还差最后一步：把子域绑到 Worker。**

1. Cloudflare 控制台 → **Workers 和 Pages → auth-asset-api → Domains 标签**
   → **Add → Custom domain**
2. 填 `api.my-gscd.de5.net` → 确认，等状态变"有效"（DNS + 证书自动配，1~3 分钟）
3. 验证：`curl https://api.my-gscd.de5.net/` 应返回
   `{"ok":true,"service":"user-asset-api"}`
4. 若 Domains 标签添加后 DNS 长期 NXDOMAIN：到 **Cloudflare DNS 页**手动补一条
   CNAME：`api` → `auth-asset-api.641237370.workers.dev`，**代理状态开（橙云）**
5. App「备份 → 右上角云图标 → 服务器地址」填 `https://api.my-gscd.de5.net`

## 7. 客户端接入

## 本地调试（可选）

```bash
cd cloudflare  # 或 hello world 项目
printf 'JWT_SECRET=dev-secret\nIS_DEV=1\n' > .dev.vars
npx wrangler dev        # http://127.0.0.1:8787，验证码打印在终端
```

`IS_DEV=1` 时注册照常下发验证码，但**不真实发信**，验证码只打印到终端——
整条 注册 → 验证 → 登录 链路无需任何邮件密钥即可冒烟。本地 dev 的 D1 是
miniflare 独立状态库（`cloudflare/.wrangler/state`），**与生产库完全隔离**，
测试数据不会写入线上；测完 `rm -rf cloudflare/.wrangler` 即全部清空。

### 清理生产库里的测试账号

App/README 冒烟测试用的邮箱会真实写入生产 D1，用完可在
Cloudflare 控制台 → D1 → user-asset-db → Console 执行（把邮箱换成测试用的）：

```sql
DELETE FROM favorites    WHERE user_id = (SELECT id FROM users WHERE email = 'test@example.com');
DELETE FROM email_codes  WHERE email = 'test@example.com';
DELETE FROM users        WHERE email = 'test@example.com';
```

## API 一览

| 方法 | 路径 | 鉴权 | 说明 |
|---|---|---|---|
| POST | /api/register | – | {email,password} → {ok, needVerify}；未验证重调=按新密码更新哈希并重发验证码。邮箱后缀限主流白名单（worker.js `ALLOWED_EMAIL_DOMAINS`，仅收录需手机号/实名的邮箱，拦截临时邮箱），否则 403 |
| POST | /api/verify | – | {email,code(6位)} 完成邮箱验证；users 表无此邮箱时报 404「账号不存在」 |
| POST | /api/login | – | {email,password} → {token, email, verified}（JWT 30 天） |
| POST | /api/password | Bearer | {oldPassword,newPassword} 修改密码（校验当前密码；旧 token 不失效） |
| GET | /api/me | Bearer | 账号信息（校验 token 有效性） |
| GET | /api/favorites | Bearer | {items:[{title,author,createdAt}]} |
| PUT | /api/favorites | Bearer | {mode:"merge"\|"replace", items:[{title,author}]} → {total} |

## 安全说明

- 密码：PBKDF2-SHA256（迭代次数 PW_ITERATIONS，默认 10 万），随机 16 字节盐，常数时间比较。
- 令牌：HS256 JWT，30 天过期；泄漏更换 JWT_SECRET 即全体下线。
- 验证码：10 分钟有效、错 5 次作废、常数时间比较。
- 传输：workers.dev 自带 TLS；收藏条目（作品名/作者）明文存 D1，正文永不离开客户端。
- 未做（个人应用可接受）：IP 限流、Turnstile 人机校验。需要时可在 register/login 前接入。
