#!/usr/bin/env bash
# 本地编译 macOS Release 版并启动。
# 用法: scripts/build_macos.command
set -euo pipefail
cd "$(dirname "$0")/.."

# host 侧动态库（flutter test / 打包 CLI 用）。macOS App 内的加密层由
# macos/Podfile 的 gs_crypto pod 编译；本步骤保证 test/CLI 链路可用。
if [ ! -s native/build/libgs_crypto.dylib ]; then
  echo "==> 构建 native 加密库（host dylib）"
  bash native/build.sh
fi

if [ ! -s assets/poetry.pack ]; then
  echo "==> assets/poetry.pack 缺失，先从 chinese-poetry/ 生成语料包"
  dart run tool/poetry_pack/pack.dart
fi

echo "==> flutter pub get"
flutter pub get

echo "==> flutter build macos --release"
flutter build macos --release

APP=$(ls -d build/macos/Build/Products/Release/*.app | head -1)
mkdir -p dist
rm -rf "dist/$(basename "$APP")"
cp -R "$APP" dist/
echo "==> 产物: dist/$(basename "$APP")"
open "dist/$(basename "$APP")"

echo "==> 清理 build/"
rm -rf build
