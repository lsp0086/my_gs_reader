-- user-asset-db 增量 schema（在 Cloudflare 控制台 D1 Console 执行一次，或
-- npx wrangler d1 execute user-asset-db --remote --file=schema.sql）。
-- 已有 users / assets 表保持不动。

-- 收藏同步表：只按条目存作品名与作者（正文不进服务器，客户端用语料库还原）。
CREATE TABLE IF NOT EXISTS favorites (
  user_id    INTEGER NOT NULL,
  title      TEXT NOT NULL,
  author     TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, title, author)
);

-- 邮箱注册验证码（10 分钟有效，最多错 5 次）。
CREATE TABLE IF NOT EXISTS email_codes (
  email      TEXT PRIMARY KEY,
  code       TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  attempts   INTEGER NOT NULL DEFAULT 0
);

-- users 表加邮箱验证标记。若列已存在会报 duplicate column name，忽略即可。
ALTER TABLE users ADD COLUMN email_verified INTEGER NOT NULL DEFAULT 0;
