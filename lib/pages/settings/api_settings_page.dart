/// API 接入设置页：OpenAI 兼容接口配置 + 连通性测试。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/services/llm_service.dart';
import 'package:gs_reader/services/settings_store.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_form.dart';
import 'package:gs_reader/widgets/ink_page_scaffold.dart';
import 'package:gs_reader/widgets/ink_toast.dart';
import 'package:provider/provider.dart';

class ApiSettingsPage extends StatefulWidget {
  const ApiSettingsPage({super.key});

  @override
  State<ApiSettingsPage> createState() => _ApiSettingsPageState();
}

class _ApiSettingsPageState extends State<ApiSettingsPage> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;
  late final TextEditingController _modelCtrl;
  bool _testing = false;
  String? _testResult;

  @override
  void initState() {
    super.initState();
    final s = context.read<SettingsStore>();
    _urlCtrl = TextEditingController(text: s.apiBaseUrl);
    _keyCtrl = TextEditingController(text: s.apiKey);
    _modelCtrl = TextEditingController(text: s.apiModel);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_urlCtrl.text.trim().isEmpty || _keyCtrl.text.trim().isEmpty) {
      showInkToast(context, '请填写 API 地址与密钥');
      return;
    }
    await context.read<SettingsStore>().saveApi(
          baseUrl: _urlCtrl.text,
          apiKey: _keyCtrl.text,
          model: _modelCtrl.text,
        );
    if (mounted) showInkToast(context, '已保存');
  }

  Future<void> _test() async {
    final llm = context.read<LlmService>();
    await _save();
    if (!mounted) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final msg = await llm.testConnection();
      if (!mounted) return;
      setState(() => _testResult = msg);
    } on LlmException catch (e) {
      if (!mounted) return;
      setState(() => _testResult = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _testResult = '测试失败：$e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return InkPageScaffold(
      title: 'API 接入',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
        children: [
          const Text(
            '配置 OpenAI 兼容接口（chat/completions），\n用于诗文的注释、翻译与赏析。',
            style: TextStyle(fontSize: 12.5, color: InkColors.inkFaint, height: 1.8),
          ),
          const SizedBox(height: 22),
          InkField(
            label: 'API 地址',
            controller: _urlCtrl,
            hint: 'https://api.example.com/v1',
          ),
          const Padding(
            padding: EdgeInsets.only(top: 6, left: 2),
            child: Text(
              '多数服务地址需以 /v1 结尾（如 https://api.openai.com/v1）。'
              '若测试连接成功但解析失败，通常是漏填了 /v1。',
              style: TextStyle(
                  fontSize: 11.5, color: InkColors.inkFaint, height: 1.6),
            ),
          ),
          const SizedBox(height: 18),
          InkField(
            label: 'API 密钥',
            controller: _keyCtrl,
            hint: 'sk-…',
            obscure: true,
          ),
          const SizedBox(height: 18),
          InkField(
            label: '模型名称',
            controller: _modelCtrl,
            hint: 'gpt-4o-mini / deepseek-chat …',
          ),
          const SizedBox(height: 28),
          InkPrimaryButton(text: '保存配置', onTap: _save),
          const SizedBox(height: 12),
          InkGhostButton(
            text: _testing ? '正在测试…' : '测试连接',
            onTap: _testing ? null : _test,
          ),
          if (_testResult != null) ...[
            const SizedBox(height: 16),
            Text(
              _testResult!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.7,
                color: _testResult!.startsWith('连接成功')
                    ? InkColors.vermilion
                    : InkColors.inkSoft,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
