/// 备份页：收藏导出/导入 + 右上角远程备份入口。
library;

import 'package:flutter/material.dart';
import 'package:gs_reader/remote/remote_backup_page.dart';
import 'package:gs_reader/services/backup_service.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:gs_reader/widgets/ink_page_scaffold.dart';
import 'package:gs_reader/widgets/ink_toast.dart';
import 'package:provider/provider.dart';

class BackupPage extends StatelessWidget {
  const BackupPage({super.key});

  @override
  Widget build(BuildContext context) {
    final backup = context.read<BackupService>();

    return InkPageScaffold(
      title: '备份',
      // 远程备份入口（服务器账号 / WebDAV）；lib/remote/ 公开，服务端地址在
      // 未公开的 server_config.dart 中配置。
      trailing: IconButton(
        icon: const Icon(Icons.cloud_upload_outlined,
            size: 20, color: InkColors.inkSoft),
        tooltip: '远程备份',
        onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const RemoteBackupPage())),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
        children: [
          const Text(
            '收藏数据可导出为 JSON 文件妥善保存，\n也可从备份文件恢复到本机（自动合并去重）。',
            style: TextStyle(fontSize: 12.5, color: InkColors.inkFaint, height: 1.8),
          ),
          const SizedBox(height: 24),
          _BackupCard(
            icon: Icons.ios_share_outlined,
            title: '导出收藏',
            subtitle: '生成 JSON 备份文件',
            onTap: () async {
              final r = await backup.exportFavorites();
              if (context.mounted) showInkToast(context, r.message);
            },
          ),
          const SizedBox(height: 14),
          _BackupCard(
            icon: Icons.download_outlined,
            title: '导入收藏',
            subtitle: '从备份文件恢复（合并去重）',
            onTap: () async {
              final r = await backup.importFavorites();
              if (context.mounted) showInkToast(context, r.message);
            },
          ),
        ],
      ),
    );
  }
}

class _BackupCard extends StatelessWidget {
  const _BackupCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 本地 Material：把 Ink 装饰约束在本卡片的 ink 层（随 ListView 视口裁剪），
    // 否则会画到根 Material 的全屏 ink 层，上滚时透到页面顶部安全区外。
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Ink(
        decoration: BoxDecoration(
          color: InkColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: InkColors.hairline, width: 0.8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: InkColors.vermilionFaint,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 21, color: InkColors.vermilion),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            fontFamilyFallback: kSerifFallback)),
                    const SizedBox(height: 3),
                    Text(subtitle,
                        style: const TextStyle(
                            fontSize: 12, color: InkColors.inkFaint)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
