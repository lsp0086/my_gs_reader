/// 设置 tab：收藏 / 备份 / API 接入 三个入口 + 关于信息。
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gs_reader/pages/settings/api_settings_page.dart';
import 'package:gs_reader/pages/settings/backup_page.dart';
import 'package:gs_reader/pages/settings/favorites_page.dart';
import 'package:gs_reader/services/favorites_db.dart';
import 'package:gs_reader/services/settings_store.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_settings_row.dart';
import 'package:provider/provider.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final favorites = context.watch<FavoritesService>();
    final settings = context.watch<SettingsStore>();

    return SafeArea(
      bottom: false,
      child: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(22, 14, 22, 8),
            child: Text('设置',
                style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 6,
                    fontFamilyFallback: kSerifFallback)),
          ),
          const InkSectionLabel('我的'),
          InkSettingsRow(
            icon: Icons.bookmarks_outlined,
            title: '收藏',
            subtitle: favorites.count > 0
                ? '已收藏 ${favorites.count} 篇诗文'
                : '收藏喜欢的诗文，随时翻阅',
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const FavoritesPage())),
          ),
          const InkSectionLabel('数据'),
          InkSettingsRow(
            icon: Icons.ios_share_outlined,
            title: '备份',
            subtitle: '导出 / 导入收藏数据',
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const BackupPage())),
          ),
          const InkSectionLabel('服务'),
          InkSettingsRow(
            icon: Icons.vpn_key_outlined,
            title: 'API 接入',
            subtitle: settings.apiConfigured
                ? '已配置 · ${settings.apiModel}'
                : '接入 AI 服务，获得注释、翻译与赏析',
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ApiSettingsPage())),
          ),
          const InkSectionLabel('显示'),
          InkSettingsRow(
            icon: Icons.translate_outlined,
            title: '繁體顯示',
            subtitle: '以繁体字形展示诗文（单字简繁转换，搜索与收藏不受影响）',
            trailing: Switch(
              value: settings.traditional,
              activeTrackColor: InkColors.vermilion,
              onChanged: (v) => context.read<SettingsStore>().setTraditional(v),
            ),
          ),
          const InkSectionLabel('关于'),
          InkSettingsRow(
            leading: SvgPicture.asset('assets/gs_reader_icon.svg'),
            title: '古诗词典',
            subtitle: 'v1.0.7 · 纸墨为怀，诗以载道',
            showChevron: false,
          ),
          const Padding(
            padding: EdgeInsets.all(22),
            child: Text(
              '语料源自公开古籍数据集，\n打包为 GSPK 二进制资源随应用分发。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: InkColors.inkFaint, height: 1.8),
            ),
          ),
        ],
      ),
    );
  }
}
