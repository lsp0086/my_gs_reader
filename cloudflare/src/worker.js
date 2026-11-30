/**
 * user-asset worker：注册（邮箱验证码）/ 登录 / 修改密码 / 收藏同步。
 *
 * 纯 JS 单文件、无构建步骤。部署：把本文件内容整体替换 hello world 项目
 * 的 src/index.ts（或 src/index.js）内容即可（纯 JS 是合法 TS，esbuild 不做类型检查）。
 *
 * 数据库（D1，binding 名必须为 DB，database_name = user-asset-db）：
 *   users(id, email, password_hash, email_verified)   —— 在你已建的表上加一列
 *   assets(id, user_id, asset_name, amount)           —— 保留不动，本 worker 暂不使用
 *   favorites(user_id, title, author, created_at)     —— 新表，见 schema.sql
 *   email_codes(email, code, expires_at, attempts)    —— 新表，见 schema.sql
 *
 * 配置：
 *   wrangler.toml [vars]  PW_ITERATIONS  PBKDF2 迭代次数（默认 100000；免费版若报
 *                         "Worker exceeded CPU time" 可降为 30000）
 *                         MAIL_FROM     发件人，格式 "发送显示名 <邮箱>" 或纯邮箱。
*                         MailSenpai（默认通道）下应为已验证发件邮箱，如
*                         "古诗阅读器 <send@send.my-gscd.de5.net>"
*                         SMTP_HOST     SMTP 服务器（默认 relay.mailsenpai.com）
*                         SMTP_PORT     端口（默认 2525，STARTTLS）
*                         EHLO_DOMAIN   SMTP 握手指定的域（默认 my-gscd.de5.net）
 *                         Brevo 模式下必须是你在 Brevo 后台验证过的发件邮箱；
 *                         Resend 模式下须为已验证域名地址（或 onboarding@resend.dev）
 *   secrets               JWT_SECRET     必配，登录令牌签名密钥（随机长字符串）
 *                         BREVO_API_KEY  可选，首选发信通道（每天 300 封免费，
 *                                        验证一个发件邮箱即可发给任意人，国内可达）
 *                         RESEND_API_KEY 可选，备用通道（不绑域名只能发给 Resend
 *                                        注册邮箱）；两者都未配置则注册免验证
 *   .dev.vars（本地）      JWT_SECRET=dev-secret、IS_DEV=1（本地 dev 走验证码流程但
 *                         不真实发信，验证码打印到控制台）
 *
 * 发信通道优先级：SMTP_USER/SMTP_PASS（MailSend，见 README 第 4 节；SMTP 专用密码，
 * 非 msp_ 开头的 API key）→ BREVO_API_KEY → RESEND_API_KEY → 均未配置则注册免验证
 */

import { connect } from 'cloudflare:sockets';

const TOKEN_TTL_SECONDS = 30 * 24 * 3600; // 登录令牌有效期 30 天
const CODE_TTL_SECONDS = 600; // 验证码 10 分钟
const CODE_MAX_ATTEMPTS = 5;
const FAVORITES_PULL_LIMIT = 20000;
const FAVORITES_PUSH_LIMIT = 5000; // 单请求上限（客户端按需分包）
const BATCH_SIZE = 200; // D1 batch 每批语句数
const TITLE_MAX = 200;
const AUTHOR_MAX = 100;

// 注册邮箱后缀白名单：仅收录需手机号/实名验证、难以批量注册的主流邮箱，
// 拦截临时邮箱（10minutemail 等）与匿名邮箱（Proton 等）薅验证码/批量注册。
// 与 lib/remote/remote_backup_page.dart 的 _kEmailDomains 保持同步（此处为最终校验）。
const ALLOWED_EMAIL_DOMAINS = new Set([
  // 国内（注册需手机号/实名）
  'qq.com', 'foxmail.com',
  '163.com', '126.com', 'yeah.net',
  'sina.com', 'sohu.com',
  '139.com', '189.cn', 'aliyun.com',
  // 国际（注册需手机号验证）
  'gmail.com', 'outlook.com', 'hotmail.com', 'live.com',
  'icloud.com', 'yahoo.com',
]);

/** 邮箱是否属于白名单后缀（取最后一个 @ 之后的部分）。 */
function isAllowedEmailDomain(email) {
  const at = email.lastIndexOf('@');
  return at !== -1 && ALLOWED_EMAIL_DOMAINS.has(email.slice(at + 1));
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;
    try {
      if (request.method === 'GET' && (path === '/' || path === '/api/health')) {
        return ok({
          ok: true,
          service: 'user-asset-api',
          // 诊断：已配置的发信通道（不泄露密钥，仅布尔）
          mail: {
            smtp: Boolean(env.SMTP_USER && env.SMTP_PASS),
            brevo: Boolean(env.BREVO_API_KEY),
            resend: Boolean(env.RESEND_API_KEY),
            from: parseMailFrom(env.MAIL_FROM).address || null,
          },
        });
      }
      if (request.method === 'POST' && path === '/api/register') return handleRegister(request, env);
      if (request.method === 'POST' && path === '/api/verify') return handleVerify(request, env);
      if (request.method === 'POST' && path === '/api/login') return handleLogin(request, env);
      if (request.method === 'POST' && path === '/api/password') return handlePasswordChange(request, env);
      if (request.method === 'GET' && path === '/api/me') return handleMe(request, env);
      if (path === '/api/favorites') {
        if (request.method === 'GET') return handleFavoritesGet(request, env);
        if (request.method === 'PUT') return handleFavoritesPut(request, env);
      }
      return err('接口不存在', 404);
    } catch (e) {
      console.error('unhandled error:', path, e);
      return err('服务器内部错误', 500);
    }
  },
};

/* ********************************* 处理器 ********************************* */

async function handleRegister(request, env) {
  const body = await readJson(request);
  const email = normalizeEmail(body.email);
  const password = typeof body.password === 'string' ? body.password : '';
  if (!isValidEmail(email)) return err('邮箱格式不正确', 400);
  if (!isAllowedEmailDomain(email)) {
    return err('暂仅支持主流邮箱注册（QQ/163/Gmail/Outlook 等）', 403);
  }
  if (password.length < 6 || password.length > 128) return err('密码需为 6-128 位', 400);

  const existing = await env.DB.prepare('SELECT id, email_verified FROM users WHERE email = ?')
    .bind(email)
    .first();
  const iterations = Math.max(1000, parseInt(env.PW_ITERATIONS || '100000', 10) || 100000);
  if (existing) {
    // 已注册但从未完成验证：视为重发验证码，避免用户卡死。
    // 同时用本次提交的密码覆盖旧哈希——用户常在"返回重新填写"后改密码再注册，
    // 若不更新，verify 通过后登录会对不上哈希，误报"邮箱或密码不正确"。
    if (!existing.email_verified && (mailProviderReady(env) || env.IS_DEV)) {
      const hash = await hashPassword(password, iterations);
      await env.DB.prepare('UPDATE users SET password_hash = ? WHERE email = ?')
        .bind(hash, email)
        .run();
      const sent = await issueAndSendCode(env, email);
      if (!sent.ok) return err(`验证码邮件发送失败：${sent.reason || '未知原因'}`, 502);
      return ok({ ok: true, needVerify: true, resent: true });
    }
    return err('该邮箱已注册，请直接登录', 409);
  }
  const hash = await hashPassword(password, iterations);
  await env.DB.prepare('INSERT INTO users (email, password_hash, email_verified) VALUES (?, ?, 0)')
    .bind(email, hash)
    .run();

  let needVerify = false;
  if (mailProviderReady(env) || env.IS_DEV) {
    const sent = await issueAndSendCode(env, email);
    if (!sent.ok) return err(`验证码邮件发送失败：${sent.reason || '未知原因'}`, 502);
    needVerify = true;
  }
  return ok({ ok: true, needVerify }, 201);
}

async function handleVerify(request, env) {
  const body = await readJson(request);
  const email = normalizeEmail(body.email);
  const code = String(body.code ?? '').trim();
  if (!isValidEmail(email) || !/^\d{6}$/.test(code)) return err('参数不正确', 400);

  const row = await env.DB.prepare('SELECT code, expires_at, attempts FROM email_codes WHERE email = ?')
    .bind(email)
    .first();
  if (!row) return err('验证码不存在或已过期，请重新获取', 400);
  if (row.attempts >= CODE_MAX_ATTEMPTS) return err('错误次数过多，请重新获取验证码', 429);
  if (row.expires_at < nowSeconds()) return err('验证码已过期，请重新获取', 400);
  if (!constantTimeEqual(code, String(row.code))) {
    await env.DB.prepare('UPDATE email_codes SET attempts = attempts + 1 WHERE email = ?')
      .bind(email)
      .run();
    return err('验证码不正确', 400);
  }
  const results = await env.DB.batch([
    env.DB.prepare('UPDATE users SET email_verified = 1 WHERE email = ?').bind(email),
    env.DB.prepare('DELETE FROM email_codes WHERE email = ?').bind(email),
  ]);
  // users 表没有该行（如线上旧版注册未入库）时 UPDATE 影响 0 行：
  // 必须在这里报错，否则 verify 假装成功、登录时才误报"邮箱或密码不正确"。
  const changed = (results && results[0] && results[0].meta && results[0].meta.changes) || 0;
  if (!changed) return err('账号不存在，请重新注册', 404);
  return ok({ ok: true });
}

async function handleLogin(request, env) {
  if (!env.JWT_SECRET) return err('服务端未配置 JWT_SECRET', 500);
  const body = await readJson(request);
  const email = normalizeEmail(body.email);
  const password = typeof body.password === 'string' ? body.password : '';
  if (!isValidEmail(email) || !password) return err('邮箱或密码不正确', 401);

  const row = await env.DB.prepare('SELECT id, password_hash, email_verified FROM users WHERE email = ?')
    .bind(email)
    .first();
  if (!row || !(await verifyPassword(password, row.password_hash))) {
    return err('邮箱或密码不正确', 401);
  }
  const token = await signJwt(
    { sub: row.id, email, exp: nowSeconds() + TOKEN_TTL_SECONDS },
    env.JWT_SECRET,
  );
  return ok({ token, email, verified: !!row.email_verified });
}

async function handleMe(request, env) {
  const payload = await requireAuth(request, env);
  if (payload.error) return payload.error;
  const row = await env.DB.prepare('SELECT email, email_verified FROM users WHERE id = ?')
    .bind(payload.sub)
    .first();
  if (!row) return err('账号不存在', 401);
  return ok({ email: row.email, verified: !!row.email_verified });
}

/** 修改密码：需登录态，校验当前密码后再覆盖哈希。已有 token 不失效，下次登录用新密码。 */
async function handlePasswordChange(request, env) {
  const payload = await requireAuth(request, env);
  if (payload.error) return payload.error;
  const body = await readJson(request);
  const oldPassword = typeof body.oldPassword === 'string' ? body.oldPassword : '';
  const newPassword = typeof body.newPassword === 'string' ? body.newPassword : '';
  if (!oldPassword) return err('请输入当前密码', 400);
  if (newPassword.length < 6 || newPassword.length > 128) return err('新密码需为 6-128 位', 400);
  if (newPassword === oldPassword) return err('新密码不能与当前密码相同', 400);

  const row = await env.DB.prepare('SELECT id, password_hash FROM users WHERE id = ?')
    .bind(payload.sub)
    .first();
  if (!row || !(await verifyPassword(oldPassword, row.password_hash))) {
    return err('当前密码不正确', 401);
  }

  const iterations = Math.max(1000, parseInt(env.PW_ITERATIONS || '100000', 10) || 100000);
  const hash = await hashPassword(newPassword, iterations);
  await env.DB.prepare('UPDATE users SET password_hash = ? WHERE id = ?').bind(hash, row.id).run();
  return ok({ ok: true });
}

async function handleFavoritesGet(request, env) {
  const payload = await requireAuth(request, env);
  if (payload.error) return payload.error;
  const { results } = await env.DB.prepare(
    `SELECT title, author, created_at FROM favorites
     WHERE user_id = ? ORDER BY created_at DESC LIMIT ${FAVORITES_PULL_LIMIT}`,
  )
    .bind(payload.sub)
    .all();
  return ok({
    items: (results || []).map((r) => ({
      title: r.title,
      author: r.author ?? '',
      createdAt: r.created_at,
    })),
  });
}

async function handleFavoritesPut(request, env) {
  const payload = await requireAuth(request, env);
  if (payload.error) return payload.error;
  const body = await readJson(request);
  const replace = body.mode === 'replace';
  const rawItems = Array.isArray(body.items) ? body.items : [];
  if (rawItems.length > FAVORITES_PUSH_LIMIT) {
    return err(`单次最多 ${FAVORITES_PUSH_LIMIT} 条`, 400);
  }

  const items = [];
  for (const it of rawItems) {
    const title = str(it && it.title).trim();
    const author = str(it && it.author).trim();
    if (!title || title.length > TITLE_MAX || author.length > AUTHOR_MAX) continue;
    items.push({ title, author });
  }

  const statements = [];
  if (replace) {
    statements.push(env.DB.prepare('DELETE FROM favorites WHERE user_id = ?').bind(payload.sub));
  }
  const createdAt = nowSeconds();
  for (const it of items) {
    statements.push(
      env.DB.prepare(
        'INSERT OR IGNORE INTO favorites (user_id, title, author, created_at) VALUES (?, ?, ?, ?)',
      ).bind(payload.sub, it.title, it.author, createdAt),
    );
  }
  for (let i = 0; i < statements.length; i += BATCH_SIZE) {
    await env.DB.batch(statements.slice(i, i + BATCH_SIZE));
  }
  if (statements.length === 0) return ok({ ok: true, total: 0 });

  const countRow = await env.DB.prepare('SELECT COUNT(*) AS n FROM favorites WHERE user_id = ?')
    .bind(payload.sub)
    .first();
  return ok({ ok: true, total: countRow ? countRow.n : 0 });
}

/* ******************************** 邮箱验证码 ******************************** */

/** 是否配置了任一发信通道（MailSender 主通道，Brevo/Resend 兜底）。 */
function mailProviderReady(env) {
  return Boolean(env.SMTP_USER || env.BREVO_API_KEY || env.RESEND_API_KEY);
}

/**
 * 生成并下发 6 位验证码：写 email_codes（10 分钟有效），并按所配通道发邮件。
 * 返回 { ok, reason }：ok=false 时 reason 带服务器原文，便于定位问题。
 */
async function issueAndSendCode(env, email) {
  const code = String(Math.floor(100000 + Math.random() * 900000));
  await env.DB.prepare(
    `INSERT INTO email_codes (email, code, expires_at, attempts) VALUES (?, ?, ?, 0)
     ON CONFLICT(email) DO UPDATE SET code = excluded.code,
       expires_at = excluded.expires_at, attempts = 0`,
  )
    .bind(email, code, nowSeconds() + CODE_TTL_SECONDS)
    .run();

  // 本地 dev：不真实发信，验证码只打印到控制台（生产不设 IS_DEV，不受影响）
  if (env.IS_DEV) {
    console.log(`[dev] 验证码 ${email} -> ${code}（IS_DEV=1，跳过真实发信）`);
    return { ok: true };
  }

  const html =
    `<div style="font-family:serif;padding:16px">` +
    `<p>你的注册验证码：</p>` +
    `<p style="font-size:24px;letter-spacing:6px"><b>${code}</b></p>` +
    `<p style="color:#888">10 分钟内有效；若非本人操作请忽略本邮件。</p></div>`;

  try {
    let primaryFail = null;
    if (env.SMTP_USER) {
      const r = await sendViaSmtp(env, email, html);
      if (r.ok) return r;
      primaryFail = r; // 主通道失败，记原因，仍尝试兜底
    }
    if (env.BREVO_API_KEY) {
      const r = await sendViaBrevo(env, email, html);
      if (r.ok) return r;
    }
    if (env.RESEND_API_KEY) {
      const r = await sendViaResend(env, email, html);
      if (r.ok) return r;
    }
    return primaryFail || { ok: false, reason: '未配置任何发信通道' };
  } catch (e) {
    console.error('验证码发信异常:', e);
    return { ok: false, reason: (e && e.message) || String(e) };
  }
}

/* ****************************** SMTP 原生发信 ****************************** *
 * 基于 cloudflare:sockets 的 STARTTLS。MailSenpai 等国内 SMTP 供应商的凭据
 * 走这里；流程与本地 Node 冒烟脚本一致：
 *   连接(明) → 220 banner → EHLO → STARTTLS(220) → startTls() 升级
 *   → EHLO → AUTH LOGIN → MAIL FROM → RCPT TO → DATA → 投递 → QUIT
 */

/** 生成一个 SMTP 会话（逐次获取 reader/writer 锁，用完即释）。
 *
 * 为什么不用常驻 reader/writer：startTls() 后新 socket 的 readable/writable 与旧
 * socket 共享底层流，若旧会话持有锁（尤其 read() 未决时 releaseLock 会静默失败），
 * 新会话 getReader()/getWriter() 会抛 "has been locked"。拉取式设计保证
 * startTls() 前后均无锁持有，是 workerd 上唯一稳妥的写法。
 */
function createSmtpSession(socket) {
  const dec = new TextDecoder();
  const enc = new TextEncoder();
  let buf = '';

  const withTimeout = (p, ms) =>
    Promise.race([p, new Promise((_, rej) =>
      setTimeout(() => rej(new Error('SMTP 响应超时')), ms))]);

  /** 读一块数据进 buf；EOF 时注入 "\r\n" 哨兵让行解析收尾。返回 false 表示 EOF。 */
  async function pullChunk() {
    const reader = socket.readable.getReader();
    try {
      const { value, done } = await reader.read();
      if (done) {
        buf += '\r\n';
        return false;
      }
      buf += dec.decode(value, { stream: true });
      return true;
    } finally {
      try { reader.releaseLock(); } catch (_) { /* 无未决 read，必成功 */ }
    }
  }

  /** 从 buf/流读出一行（CRLF 结尾）。 */
  async function readLine(timeoutMs) {
    for (;;) {
      const idx = buf.indexOf('\r\n');
      if (idx !== -1) {
        const line = buf.slice(0, idx);
        buf = buf.slice(idx + 2);
        return line;
      }
      if (!(await withTimeout(pullChunk(), timeoutMs))) {
        // EOF：把残留内容作为最后一行返回（通常是空串）
        const rest = buf;
        buf = '';
        return rest;
      }
    }
  }

  return {
    /** 读取一条完整响应；多行 "NNN-" 续行合并进 text。返回 { code, text }。 */
    async readResponse(timeoutMs = 15000) {
      let acc = '';
      for (;;) {
        const line = await withTimeout(readLine(timeoutMs), timeoutMs);
        if (line.length >= 4 && line[3] === '-') {
          acc += line + '\n';
          continue;
        }
        return { code: line.slice(0, 3), text: (acc + line).slice(0, 300) };
      }
    },
    async send(command) {
      const writer = socket.writable.getWriter();
      try {
        await writer.write(enc.encode(command + '\r\n'));
      } finally {
        try { writer.releaseLock(); } catch (_) { /* 同上 */ }
      }
    },
    async sendRaw(text) {
      const writer = socket.writable.getWriter();
      try {
        await writer.write(enc.encode(text));
      } finally {
        try { writer.releaseLock(); } catch (_) { /* 同上 */ }
      }
    },
    };
}

/** 校验响应码（response = { code, text }），不符则抛错（带阶段与服务器原文）。 */
function expectCode(response, prefix, stage) {
  if (!response || !response.code || !response.code.startsWith(prefix)) {
    const text = (response && response.text) || '无响应';
    throw new Error(`${stage || 'SMTP'} 响应异常（期望 ${prefix}xxx）：${text.slice(0, 200)}`);
  }
}

/**
 * 经 SMTP（STARTTLS + AUTH LOGIN）发送验证码邮件。
 * 需 env：SMTP_USER、SMTP_PASS、MAIL_FROM；可选 SMTP_HOST/PORT/EHLO_DOMAIN。
 * 返回 { ok, reason }。
 */
async function sendViaSmtp(env, email, html) {
  const host = String(env.SMTP_HOST || 'relay.mailsenpai.com');
  const port = Number(env.SMTP_PORT || 2525);
  const user = String(env.SMTP_USER || '');
  const pass = String(env.SMTP_PASS || '');
  const ehlo = String(env.EHLO_DOMAIN || 'my-gscd.de5.net');
  const from = parseMailFrom(env.MAIL_FROM);
  if (!user || !pass || !from.address) {
    return { ok: false, reason: 'SMTP_USER/SMTP_PASS/MAIL_FROM 未配置完整' };
  }

  let session;
  try {
    const socket = connect({ hostname: host, port }, { secureTransport: 'starttls' });
    session = createSmtpSession(socket);

    expectCode(await session.readResponse(), '220', 'banner');
    await session.send(`EHLO ${ehlo}`);
    expectCode(await session.readResponse(), '250', 'EHLO');
    await session.send('STARTTLS');
    expectCode(await session.readResponse(), '220', 'STARTTLS');

    // 拉取式会话不持有任何 reader/writer 锁，startTls() 前后均无锁问题
    // （旧版曾因共享底层流 + releaseLock 失败报 "has been locked"）。
    const tlsSession = createSmtpSession(socket.startTls());

    await tlsSession.send(`EHLO ${ehlo}`);
    expectCode(await tlsSession.readResponse(), '250', 'TLS-EHLO');
    await tlsSession.send('AUTH LOGIN');
    expectCode(await tlsSession.readResponse(), '334', 'AUTH');
    await tlsSession.send(b64Encode(user));
    expectCode(await tlsSession.readResponse(), '334', 'AUTH-user');
    await tlsSession.send(b64Encode(pass));
    expectCode(await tlsSession.readResponse(), '235', 'AUTH-pass');

    await tlsSession.send(`MAIL FROM:<${from.address}>`);
    expectCode(await tlsSession.readResponse(), '250', 'MAIL FROM');
    await tlsSession.send(`RCPT TO:<${email}>`);
    expectCode(await tlsSession.readResponse(), '250', 'RCPT TO');
    await tlsSession.send('DATA');
    expectCode(await tlsSession.readResponse(), '354', 'DATA');

    const msg =
      `From: ${from.name ? `${quoteLocal(from.name)} ` : ''}<${from.address}>\r\n` +
      `To: <${email}>\r\n` +
      `Subject: 古诗阅读器 · 注册验证码\r\n` +
      `Content-Type: text/html; charset=UTF-8\r\n` +
      `MIME-Version: 1.0\r\n` +
      `\r\n${html}\r\n.\r\n`;
    await tlsSession.sendRaw(msg);
    expectCode(await tlsSession.readResponse(), '250', '投递');

    await tlsSession.send('QUIT');
    try { await tlsSession.readResponse(3000); } catch (_) { /* 部分服务端直接断开 */ }
    return { ok: true };
  } catch (e) {
    const reason = (e && e.message) || String(e);
    console.error('SMTP 发信失败:', reason);
    return { ok: false, reason };
  }
}

/** 标准 base64（Workers 无 Buffer）。 */
function b64Encode(str) {
  return btoa(String.fromCharCode(...new TextEncoder().encode(str)));
}

/** 若发件显示名含特殊字符则用双引号包裹。 */
function quoteLocal(name) {
  return /^[\w \-\u4e00-\u9fff]+$/.test(name) ? name : `"${name}"`;
}

/** Brevo（原 Sendinblue）：验证一个发件邮箱即可发任意收件人，免费 300 封/天。 */
async function sendViaBrevo(env, email, html) {
  const { name, address } = parseMailFrom(env.MAIL_FROM);
  if (!address) {
    console.error('Brevo 发信失败: MAIL_FROM 未配置');
    return false;
  }
  const resp = await fetch('https://api.brevo.com/v3/smtp/email', {
    method: 'POST',
    headers: {
      'api-key': env.BREVO_API_KEY,
      'Content-Type': 'application/json',
      accept: 'application/json',
    },
    body: JSON.stringify({
      sender: { name: name || '古诗阅读器', email: address },
      to: [{ email }],
      subject: '古诗阅读器 · 注册验证码',
      htmlContent: html,
    }),
  });
  if (!resp.ok) {
    console.error('Brevo 发信失败:', resp.status, await resp.text());
    return false;
  }
  return true;
}

/** Resend：需已验证域名才能发任意收件人；否则只能发到 Resend 注册邮箱。 */
async function sendViaResend(env, email, html) {
  const resp = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${env.RESEND_API_KEY}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      from: env.MAIL_FROM || '古诗阅读器 <onboarding@resend.dev>',
      to: email,
      subject: '古诗阅读器 · 注册验证码',
      html,
    }),
  });
  if (!resp.ok) {
    console.error('Resend 发信失败:', resp.status, await resp.text());
    return false;
  }
  return true;
}

/** 解析 "名称 <a@b.c>" 或纯地址。 */
function parseMailFrom(v) {
  const s = String(v || '').trim();
  const m = /^(.*?)\s*<([^>]+)>\s*$/.exec(s);
  if (m) return { name: m[1].replace(/^"|"$/g, '').trim(), address: m[2].trim() };
  return { name: '', address: s };
}

/* ******************************** 密码与令牌 ******************************** */

async function hashPassword(password, iterations) {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const hash = await pbkdf2(password, salt, iterations);
  return `pbkdf2$${iterations}$${toHex(salt)}$${toHex(hash)}`;
}

async function verifyPassword(password, stored) {
  const parts = String(stored || '').split('$');
  if (parts.length !== 4 || parts[0] !== 'pbkdf2') return false;
  const iterations = parseInt(parts[1], 10);
  const salt = fromHex(parts[2]);
  const expected = parts[3];
  if (!Number.isFinite(iterations) || !salt) return false;
  const hash = await pbkdf2(password, salt, iterations);
  return constantTimeEqual(toHex(hash), expected);
}

async function pbkdf2(password, salt, iterations) {
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(password),
    'PBKDF2',
    false,
    ['deriveBits'],
  );
  const bits = await crypto.subtle.deriveBits(
    { name: 'PBKDF2', hash: 'SHA-256', salt, iterations },
    key,
    256,
  );
  return new Uint8Array(bits);
}

/* ************************************ JWT ************************************ */

async function signJwt(payload, secret) {
  const enc = new TextEncoder();
  const header = b64urlEncode(enc.encode(JSON.stringify({ alg: 'HS256', typ: 'JWT' })));
  const body = b64urlEncode(enc.encode(JSON.stringify(payload)));
  const data = enc.encode(`${header}.${body}`);
  const sig = await crypto.subtle.sign('HMAC', await hmacKey(secret), data);
  return `${header}.${body}.${b64urlEncode(new Uint8Array(sig))}`;
}

async function verifyJwt(token, secret) {
  const parts = String(token).split('.');
  if (parts.length !== 3) return null;
  const enc = new TextEncoder();
  const valid = await crypto.subtle.verify(
    'HMAC',
    await hmacKey(secret),
    b64urlDecode(parts[2]),
    enc.encode(`${parts[0]}.${parts[1]}`),
  );
  if (!valid) return null;
  let payload;
  try {
    payload = JSON.parse(new TextDecoder().decode(b64urlDecode(parts[1])));
  } catch {
    return null;
  }
  if (typeof payload.exp !== 'number' || payload.exp < nowSeconds()) return null;
  return payload;
}

async function hmacKey(secret) {
  return crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign', 'verify'],
  );
}

/** 校验 Authorization: Bearer <jwt>；失败时返回 { error }，成功返回 payload。 */
async function requireAuth(request, env) {
  const m = /^Bearer\s+(.+)$/.exec(request.headers.get('Authorization') || '');
  if (!m || !env.JWT_SECRET) return { error: err('未登录或登录已过期', 401) };
  const payload = await verifyJwt(m[1].trim(), env.JWT_SECRET);
  if (!payload || typeof payload.sub !== 'number') {
    return { error: err('未登录或登录已过期', 401) };
  }
  return payload;
}

/* ********************************** 小工具 ********************************** */

function ok(data, status = 200) {
  return Response.json(data, { status });
}

function err(message, status = 400) {
  return Response.json({ error: message }, { status });
}

async function readJson(request) {
  try {
    const body = await request.json();
    return body && typeof body === 'object' ? body : {};
  } catch {
    return {};
  }
}

function nowSeconds() {
  return Math.floor(Date.now() / 1000);
}

function str(v) {
  return typeof v === 'string' ? v : '';
}

function normalizeEmail(v) {
  return str(v).trim().toLowerCase();
}

function isValidEmail(v) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(v) && v.length <= 254;
}

/** 常数时间字符串比较，防时序侧信道。 */
function constantTimeEqual(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function toHex(bytes) {
  let out = '';
  for (const b of bytes) out += b.toString(16).padStart(2, '0');
  return out;
}

function fromHex(hex) {
  if (!/^[0-9a-f]*$/.test(hex) || hex.length % 2 !== 0) return null;
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  return out;
}

function b64urlEncode(bytes) {
  let bin = '';
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function b64urlDecode(s) {
  let std = s.replace(/-/g, '+').replace(/_/g, '/');
  while (std.length % 4 !== 0) std += '=';
  const bin = atob(std);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}
