/// 远程备份页：底栏切换「服务器账号」与「WebDAV 网盘」两条通道。
///
/// 服务器通道：注册（邮箱验证码）/ 登录 / 修改密码 / 收藏按条目（作品名+作者）上传与拉取。
/// WebDAV 通道：完整收藏快照 JSON（可选口令加密）上传 / 恢复。
///
/// 本目录（lib/remote/）与 cloudflare/ 均属服务器交互与加密代码，
/// 开源时整体忽略（backup_page.dart 中的入口引用一并移除即可）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gs_reader/data/poetry_repository.dart';
import 'package:gs_reader/remote/account_api.dart';
import 'package:gs_reader/remote/backup_crypto.dart';
import 'package:gs_reader/remote/favorite_sync.dart';
import 'package:gs_reader/remote/tls_fallback.dart';
import 'package:gs_reader/remote/webdav_client.dart';
import 'package:gs_reader/services/favorites_db.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_form.dart';
import 'package:gs_reader/widgets/ink_page_scaffold.dart';
import 'package:gs_reader/widgets/ink_toast.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// WebDAV 云端固定路径（覆盖式单文件备份）。
const String _kWebdavPath = 'gs_reader/favorites_backup.json';

/// 允许注册的邮箱后缀：仅收录需手机号/实名验证、难以批量注册的主流邮箱，
/// 拦截临时邮箱（10minutemail 等）与匿名邮箱（Proton 等）批量注册。
/// 与 cloudflare/src/worker.js 的 ALLOWED_EMAIL_DOMAINS 保持同步（服务端为最终校验）。
const List<String> _kEmailDomains = [
  // 国内（注册需手机号/实名）
  'qq.com', 'foxmail.com',
  '163.com', '126.com', 'yeah.net',
  'sina.com', 'sohu.com',
  '139.com', '189.cn', 'aliyun.com',
  // 国际（注册需手机号验证）
  'gmail.com', 'outlook.com', 'hotmail.com', 'live.com',
  'icloud.com', 'yahoo.com',
];

class RemoteBackupPage extends StatefulWidget {
  const RemoteBackupPage({super.key});

  @override
  State<RemoteBackupPage> createState() => _RemoteBackupPageState();
}

class _RemoteBackupPageState extends State<RemoteBackupPage> {
  SharedPreferences? _prefs;
  AccountApi? _api;
  FavoriteSync? _sync;
  bool _serverChannel = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _prefs = p;
        _api = AccountApi(p);
      });
      // 后台校验已存 token，失效则静默登出（api.notify 会驱动 UI 刷新）。
      if (_api!.loggedIn) {
        _api!.checkSession().catchError((_) => false);
      }
    });
  }

  FavoriteSync _syncOf() {
    return _sync ??= FavoriteSync(
      context.read<FavoritesService>(),
      context.read<PoetryRepository>().reader!,
    );
  }

  @override
  Widget build(BuildContext context) {
    return InkPageScaffold(
      title: '远程备份',
      body: _prefs == null
          ? const SizedBox.shrink()
          : Column(
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: _serverChannel
                        ? _ServerPanel(
                            key: const ValueKey('server'),
                            api: _api!,
                            syncOf: _syncOf,
                          )
                        : _WebdavPanel(key: const ValueKey('webdav'), prefs: _prefs!),
                  ),
                ),
                const Divider(height: 0.8, thickness: 0.8),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      selected: {_serverChannel},
                      onSelectionChanged: (s) =>
                          setState(() => _serverChannel = s.first),
                      segments: const [
                        ButtonSegment(
                          value: true,
                          icon: Icon(Icons.dns_outlined, size: 18),
                          label: Text('服务器登录'),
                        ),
                        ButtonSegment(
                          value: false,
                          icon: Icon(Icons.folder_shared_outlined, size: 18),
                          label: Text('WebDAV'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/* ******************************* 服务器面板 ******************************* */

class _ServerPanel extends StatefulWidget {
  const _ServerPanel({super.key, required this.api, required this.syncOf});

  final AccountApi api;
  final FavoriteSync Function() syncOf;

  @override
  State<_ServerPanel> createState() => _ServerPanelState();
}

class _ServerPanelState extends State<_ServerPanel> {
  late final TextEditingController _emailCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _codeCtrl;
  late List<String> _domains;
  late String _emailDomain;
  bool _awaitCode = false;

  @override
  void initState() {
    super.initState();
    final api = widget.api;
    // 拆分已保存邮箱为「账号名 + 后缀」；后缀不在白名单（白名单收紧前的
    // 老账号）时临时补进下拉，保证仍能登录。
    var local = '';
    var domain = _kEmailDomains.first;
    final at = api.email.lastIndexOf('@');
    if (at > 0) {
      local = api.email.substring(0, at);
      domain = api.email.substring(at + 1);
    }
    _domains =
        _kEmailDomains.contains(domain) ? _kEmailDomains : [..._kEmailDomains, domain];
    _emailDomain = domain;
    _emailCtrl = TextEditingController(text: local);
    _passCtrl = TextEditingController();
    _codeCtrl = TextEditingController();
  }

  /// 当前输入的完整邮箱（账号名 + 下选后缀）。
  String get _fullEmail => '${_emailCtrl.text.trim()}@$_emailDomain';

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  /// 账号名校验（@ 后缀由下拉保证，服务端再做白名单终审）。
  bool _checkLocalPart() {
    final local = _emailCtrl.text.trim();
    if (local.isEmpty || local.contains('@') || local.contains(' ')) {
      showInkToast(context, '请输入 @ 前的邮箱账号名');
      return false;
    }
    return true;
  }

  Future<void> _register() async {
    if (!_checkLocalPart()) return;
    final needVerify = await widget.api.register(_fullEmail, _passCtrl.text);
    if (!mounted) return;
    if (needVerify) {
      setState(() => _awaitCode = true);
      showInkToast(context, '验证码已发送至邮箱（10 分钟内有效）');
    } else {
      showInkToast(context, '注册成功，请登录');
    }
  }

  Future<void> _login() async {
    if (!_checkLocalPart()) return;
    await widget.api.login(_fullEmail, _passCtrl.text);
    if (mounted) showInkToast(context, '登录成功');
  }

  Future<void> _verifyAndLogin() async {
    await widget.api.verify(_codeCtrl.text);
    await widget.api.login(_fullEmail, _passCtrl.text);
    if (mounted) showInkToast(context, '验证完成，已登录');
  }

  Future<void> _push({required bool replace}) async {
    final fav = context.read<FavoritesService>();
    final localCount = fav.count;
    if (replace) {
      final go = await _confirm(context, '覆盖云端',
          '将清空云端收藏并上传本地 $localCount 篇，确定？');
      if (!go) return;
    }
    final items = widget.syncOf().toRemote();
    final total = await widget.api.pushFavorites(items, replace: replace);
    if (mounted) {
      showInkToast(context, replace ? '已覆盖上传，云端共 $total 篇' : '已合并上传，云端共 $total 篇');
    }
  }

  Future<void> _pull() async {
    final repo = context.read<PoetryRepository>();
    if (repo.reader == null) {
      showInkToast(context, '语料库尚未加载完成，请稍后再试');
      return;
    }
    final items = await widget.api.pullFavorites();
    if (items.isEmpty) {
      if (mounted) showInkToast(context, '云端还没有收藏');
      return;
    }
    final outcome = await widget.syncOf().mergeFromRemote(items);
    if (mounted) {
      showInkToast(context,
          '已合并 ${outcome.added} 篇新收藏${outcome.missed > 0 ? '，${outcome.missed} 条未在语料库中找到' : ''}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.api,
      builder: (context, _) {
        final api = widget.api;
        return ListView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
          children: [
            const Text(
              '登录同一账号，按「作品名与作者」跨设备合并收藏；\n正文不上传，拉取时用本地语料库还原。',
              style: TextStyle(fontSize: 12.5, color: InkColors.inkFaint, height: 1.8),
            ),
            const SizedBox(height: 20),
            if (api.loggedIn) ..._loggedIn(api) else ..._loginForm(api),
          ],
        );
      },
    );
  }

  List<Widget> _loggedIn(AccountApi api) {
    final localCount = context.read<FavoritesService>().count;
    return [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: InkColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: InkColors.hairline, width: 0.8),
        ),
        child: Row(
          children: [
            const Icon(Icons.account_circle_outlined, size: 34, color: InkColors.vermilion),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(api.email,
                      style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          fontFamilyFallback: kSerifFallback),
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text('本地收藏 $localCount 篇 · 已连接古诗词典云服务',
                      style: const TextStyle(fontSize: 11.5, color: InkColors.inkFaint)),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      InkPrimaryButton(text: '上传收藏（合并）', onTap: () => runBusy(context, () => _push(replace: false))),
      const SizedBox(height: 12),
      InkGhostButton(text: '上传收藏（覆盖云端）', onTap: () => runBusy(context, () => _push(replace: true))),
      const SizedBox(height: 12),
      InkGhostButton(text: '拉取收藏（合并到本地）', onTap: () => runBusy(context, _pull)),
      const SizedBox(height: 12),
      InkGhostButton(text: '修改密码', onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => _ChangePasswordPage(api: widget.api)),
        );
      }),
      const SizedBox(height: 12),
      InkGhostButton(text: '退出登录', onTap: () async {
        await widget.api.logout();
        if (mounted) showInkToast(context, '已退出登录');
      }),
    ];
  }

  List<Widget> _loginForm(AccountApi api) {
    return [
      _EmailDomainField(
        controller: _emailCtrl,
        domains: _domains,
        value: _emailDomain,
        onChanged: (v) => setState(() => _emailDomain = v!),
      ),
      const SizedBox(height: 16),
      InkField(
        label: '密码',
        controller: _passCtrl,
        hint: '至少 6 位',
        obscure: true,
      ),
      if (_awaitCode) ...[
        const SizedBox(height: 16),
        InkField(
          label: '邮箱验证码',
          controller: _codeCtrl,
          hint: '6 位数字',
          keyboardType: TextInputType.number,
          maxLength: 6,
        ),
      ],
      const SizedBox(height: 24),
      if (_awaitCode) ...[
        InkPrimaryButton(text: '验证并登录', onTap: () => runBusy(context, _verifyAndLogin)),
        const SizedBox(height: 12),
        InkGhostButton(text: '返回重新填写', onTap: () => setState(() => _awaitCode = false)),
      ] else ...[
        InkPrimaryButton(text: '登录', onTap: () => runBusy(context, _login)),
        const SizedBox(height: 12),
        InkGhostButton(text: '注册新账号', onTap: () => runBusy(context, _register)),
      ],
    ];
  }
}

/* *************************** 邮箱后缀下拉输入 *************************** */

/// 邮箱输入：账号名手输 + 后缀下拉选框。
/// 后缀仅开放需手机号/实名验证、难以批量注册的主流邮箱（见 [_kEmailDomains]）。
class _EmailDomainField extends StatelessWidget {
  const _EmailDomainField({
    required this.controller,
    required this.domains,
    required this.value,
    required this.onChanged,
  });

  final TextEditingController controller;
  final List<String> domains;
  final String value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('邮箱',
            style: TextStyle(
                fontSize: 12.5,
                letterSpacing: 2,
                color: InkColors.inkSoft,
                fontWeight: FontWeight.w500)),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                keyboardType: TextInputType.emailAddress,
                contextMenuBuilder: inkEditContextMenu,
                style: const TextStyle(fontSize: 14, color: InkColors.ink),
                cursorColor: InkColors.vermilion,
                decoration: InputDecoration(
                  isCollapsed: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: InkColors.hairline, width: 1),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide:
                        const BorderSide(color: InkColors.vermilion, width: 1.1),
                  ),
                  hintText: '邮箱账号名（@ 前部分）',
                  hintStyle: const TextStyle(fontSize: 13, color: InkColors.inkFaint),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: InkColors.hairline, width: 1),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: value,
                  items: [
                    for (final d in domains)
                      DropdownMenuItem(
                        value: d,
                        child: Text('@$d',
                            style: const TextStyle(
                                fontSize: 13.5, color: InkColors.ink)),
                      ),
                  ],
                  onChanged: onChanged,
                  icon: const Icon(Icons.expand_more, size: 18, color: InkColors.inkFaint),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/* ***************************** 修改密码页 ***************************** */

/// 已登录态下修改密码：校验当前密码 → 服务端覆盖哈希。成功后返回上一页重新登录。
class _ChangePasswordPage extends StatefulWidget {
  const _ChangePasswordPage({required this.api});

  final AccountApi api;

  @override
  State<_ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<_ChangePasswordPage> {
  late final TextEditingController _oldCtrl;
  late final TextEditingController _newCtrl;
  late final TextEditingController _new2Ctrl;

  @override
  void initState() {
    super.initState();
    _oldCtrl = TextEditingController();
    _newCtrl = TextEditingController();
    _new2Ctrl = TextEditingController();
  }

  @override
  void dispose() {
    _oldCtrl.dispose();
    _newCtrl.dispose();
    _new2Ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final oldPw = _oldCtrl.text;
    final newPw = _newCtrl.text;
    if (oldPw.isEmpty) {
      showInkToast(context, '请输入当前密码');
      return;
    }
    if (newPw.length < 6 || newPw.length > 128) {
      showInkToast(context, '新密码需为 6-128 位');
      return;
    }
    if (newPw != _new2Ctrl.text) {
      showInkToast(context, '两次输入的新密码不一致');
      return;
    }
    await widget.api.changePassword(oldPw, newPw);
    if (!mounted) return;
    showInkToast(context, '密码已修改');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return InkPageScaffold(
      title: '修改密码',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
        children: [
          Text(
            '修改成功后请用新密码在其他设备重新登录；\n当前设备登录状态保持有效。',
            style: const TextStyle(fontSize: 12.5, color: InkColors.inkFaint, height: 1.8),
          ),
          const SizedBox(height: 20),
          InkField(label: '当前密码', controller: _oldCtrl, hint: '输入正在使用的密码', obscure: true),
          const SizedBox(height: 16),
          InkField(label: '新密码', controller: _newCtrl, hint: '至少 6 位', obscure: true),
          const SizedBox(height: 16),
          InkField(label: '确认新密码', controller: _new2Ctrl, hint: '再次输入新密码', obscure: true),
          const SizedBox(height: 24),
          InkPrimaryButton(text: '确认修改', onTap: () => runBusy(context, _submit)),
        ],
      ),
    );
  }
}

/* ******************************* WebDAV 面板 ******************************* */

class _WebdavPanel extends StatefulWidget {
  const _WebdavPanel({super.key, required this.prefs});

  final SharedPreferences prefs;

  @override
  State<_WebdavPanel> createState() => _WebdavPanelState();
}

class _WebdavPanelState extends State<_WebdavPanel> {
  static const _kUrl = 'webdav_url';
  static const _kUser = 'webdav_user';
  static const _kPass = 'webdav_pass';
  static const _kEnc = 'webdav_enc_pass';

  late final TextEditingController _urlCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _encCtrl;

  @override
  void initState() {
    super.initState();
    final p = widget.prefs;
    _urlCtrl = TextEditingController(text: p.getString(_kUrl) ?? '');
    _userCtrl = TextEditingController(text: p.getString(_kUser) ?? '');
    _passCtrl = TextEditingController(text: p.getString(_kPass) ?? '');
    _encCtrl = TextEditingController(text: p.getString(_kEnc) ?? '');
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _encCtrl.dispose();
    super.dispose();
  }

  WebDavClient _client() => WebDavClient(
        baseUrl: _urlCtrl.text,
        username: _userCtrl.text.trim(),
        password: _passCtrl.text,
      );

  Future<void> _remember() async {
    final p = widget.prefs;
    await p.setString(_kUrl, _urlCtrl.text.trim());
    await p.setString(_kUser, _userCtrl.text.trim());
    await p.setString(_kPass, _passCtrl.text);
    await p.setString(_kEnc, _encCtrl.text);
  }

  Future<void> _backup() async {
    final fav = context.read<FavoritesService>();
    if (fav.count == 0) {
      showInkToast(context, '还没有收藏，先去收藏几篇吧');
      return;
    }
    final client = _client();
    var payload = jsonEncode(fav.exportJson());
    final enc = _encCtrl.text;
    if (enc.isNotEmpty) {
      payload = await BackupCrypto.encryptString(enc, payload);
    }
    await _remember();
    await client.putString(_kWebdavPath, payload);
    if (mounted) {
      showInkToast(context, '已备份 ${fav.count} 篇${enc.isNotEmpty ? '（已加密）' : ''}');
    }
  }

  Future<void> _restore() async {
    final fav = context.read<FavoritesService>();
    final client = _client();
    var text = await client.getString(_kWebdavPath);
    final enc = _encCtrl.text;
    if (enc.isNotEmpty) {
      // 口令不为空先尝试解密；失败再按明文解析（兼容早期未加密备份）。
      try {
        text = await BackupCrypto.decryptString(enc, text);
      } on FormatException {
        // 保持原文
      }
    }
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('备份内容无法识别（口令错误？）');
    }
    final added = fav.importMerge(data);
    if (!mounted) return;
    showInkToast(context, added > 0 ? '已恢复 $added 篇新收藏' : '云端收藏均已存在');
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      children: [
        const Text(
          '完整收藏快照上传到你的 WebDAV 网盘（坚果云等）。\n填写加密口令可端到端加密，网盘服务商不可读。',
          style: TextStyle(fontSize: 12.5, color: InkColors.inkFaint, height: 1.8),
        ),
        const SizedBox(height: 20),
        InkField(
          label: 'WebDAV 地址',
          controller: _urlCtrl,
          hint: 'https://dav.jianguoyun.com/dav',
        ),
        const SizedBox(height: 16),
        InkField(
          label: '账号',
          controller: _userCtrl,
          hint: '登录邮箱',
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 16),
        InkField(
          label: '应用密码',
          controller: _passCtrl,
          hint: '坚果云需在安全选项中生成',
          obscure: true,
        ),
        const SizedBox(height: 16),
        InkField(
          label: '加密口令（可选）',
          controller: _encCtrl,
          hint: '留空则明文上传；遗忘将无法恢复',
          obscure: true,
        ),
        const SizedBox(height: 24),
        InkPrimaryButton(text: '备份到云端', onTap: () => runBusy(context, _backup)),
        const SizedBox(height: 12),
        InkGhostButton(text: '从云端恢复', onTap: () => runBusy(context, _restore)),
      ],
    );
  }
}

/* ********************************* 工具 ********************************* */

/// 全屏忙碌遮罩 + 统一错误提示。task 抛错时 toast 展示并正常返回。
Future<void> runBusy(BuildContext context, Future<void> Function() task) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: ColoredBox(
        color: Colors.black26,
        child: IgnorePointer(
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 20),
              decoration: BoxDecoration(
                color: InkColors.card,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: InkColors.hairline, width: 0.8),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.2, color: InkColors.vermilion),
                  ),
                  SizedBox(width: 14),
                  Text('处理中…', style: TextStyle(fontSize: 13.5, color: InkColors.inkSoft)),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  try {
    await task();
  } catch (e) {
    if (context.mounted) showInkToast(context, _errorText(e));
  } finally {
    if (entry.mounted) entry.remove();
  }
}

String _errorText(Object e) {
  if (e is ApiException) return e.message;
  if (e is WebDavException) return e.message;
  if (e is FormatException) return e.message;
  if (e is HandshakeException) return kTlsVerifyFailedHint;
  return '出错了：$e';
}

Future<bool> _confirm(BuildContext context, String title, String content) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: InkColors.card,
      title: Text(title,
          style: const TextStyle(fontSize: 16.5, fontFamilyFallback: kSerifFallback)),
      content: Text(content, style: const TextStyle(fontSize: 13.5, height: 1.7)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消', style: TextStyle(color: InkColors.inkSoft)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('确定', style: TextStyle(color: InkColors.vermilion)),
        ),
      ],
    ),
  );
  return r == true;
}
