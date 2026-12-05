import 'dart:io' show Directory, File, Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gs_reader/app.dart';
import 'package:gs_reader/data/poetry_repository.dart';
import 'package:gs_reader/data/s2t.dart';
import 'package:gs_reader/services/backup_service.dart';
import 'package:gs_reader/services/favorites_db.dart';
import 'package:gs_reader/services/llm_cache.dart';
import 'package:gs_reader/services/llm_service.dart';
import 'package:gs_reader/services/settings_store.dart';
import 'package:gs_reader/theme/ink_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面端窗口基准：9:16。
const double _kAspect = 9 / 16;

/// 将 CWD 切到应用自带原生库目录（仅 macOS 需要）。
///
/// macOS 原生资产（objective_c.framework 等）以相对路径 `X.framework/X` dlopen，
/// 默认按进程 CWD 解析；`flutter run` 启动时 CWD 是项目根目录，会找不到。
/// 切到 bundle 内的 Frameworks 后相对路径必然命中。
/// Windows 的 DLL 与 exe 同目录、Linux 的 .so 位于 bundle/lib 且带 rpath，
/// 均无需此修正（Linux 仅在能找到 bundle/lib 时一并切换，属无害加固）。
void _fixDesktopWorkingDirectory() {
  try {
    final exe = Platform.resolvedExecutable;
    String? nativeDir;
    if (Platform.isMacOS) {
      // …/gs_reader.app/Contents/MacOS/gs_reader → …/Contents/Frameworks
      nativeDir = '${File(exe).parent.parent.path}/Frameworks';
    } else if (Platform.isLinux) {
      // …/bundle/gs_reader → …/bundle/lib
      final lib = '${File(exe).parent.path}/lib';
      if (Directory(lib).existsSync()) nativeDir = lib;
    }
    if (nativeDir != null && Directory(nativeDir).existsSync()) {
      Directory.current = nativeDir;
    }
  } catch (e) {
    debugPrint('切换工作目录失败: $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kIsDesktop) {
    _fixDesktopWorkingDirectory();
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(405, 720),
        minimumSize: Size(324, 576),
        title: '古诗词典',
        backgroundColor: Colors.black,
        titleBarStyle: TitleBarStyle.normal,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
    await windowManager.setAspectRatio(_kAspect);
  } else {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  final s2t = S2T.fromMapText(await rootBundle.loadString('assets/s2t_map.txt'));
  final settings = SettingsStore(await SharedPreferences.getInstance());

  FavoritesService fav;
  try {
    fav = await FavoritesService.open();
  } catch (e) {
    // 兜底：数据库不可用时用内存库保证应用可用。
    debugPrint('FavoritesService.open 失败，使用内存库: $e');
    fav = FavoritesService.inMemory();
  }

  LlmCache llmCache;
  try {
    llmCache = await LlmCache.open();
  } catch (e) {
    // 兜底：缓存不可用时退化为内存缓存，不影响解析功能。
    debugPrint('LlmCache.open 失败，使用内存库: $e');
    llmCache = LlmCache.inMemory();
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => PoetryRepository(s2t)..load(),
        ),
        Provider<S2T>.value(value: s2t),
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: fav),
        Provider(create: (_) => LlmService(settings, llmCache)),
        Provider(create: (_) => BackupService(fav)),
      ],
      child: const ReaderApp(),
    ),
  );
}

class ReaderApp extends StatelessWidget {
  const ReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '古诗词典',
      debugShowCheckedModeBanner: false,
      theme: buildInkTheme(),
      home: const RootShell(),
    );
  }
}
