#!/usr/bin/env bash
# 本地编译 iOS Release 并安装到已连接的 iPhone（需 Xcode 签名，
# 工程已配置 DEVELOPMENT_TEAM，免安装时手机需信任开发者证书）。
# 用法: scripts/build_ios.command [设备ID]
set -euo pipefail
cd "$(dirname "$0")/.."

# host 侧动态库（flutter test / 打包 CLI 用）。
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

echo "==> flutter build ios --release"
flutter build ios --release

APP=build/ios/iphoneos/Runner.app
[ -d "$APP" ] || { echo "未找到 $APP"; exit 1; }

DEVICE="${1:-}"
if [ -z "$DEVICE" ]; then
  echo "==> 检测已连接的 iPhone..."
  flutter devices | grep '• ios •' || true
  DEVICE=$(flutter devices --machine | python3 -c '
import json, sys
devs = json.load(sys.stdin)
phys = [d for d in devs if d.get("targetPlatform") == "ios" and not d.get("emulator")]
print(phys[0]["id"] if phys else "")
')
fi
if [ -z "$DEVICE" ]; then
  echo "未检测到已连接的 iPhone：用数据线连接并在手机上点\"信任\"，或先 flutter devices 查看设备 ID 后传入。"
  exit 1
fi

echo "==> 安装到设备 $DEVICE"
flutter install -d "$DEVICE"

echo "==> 清理 build/"
rm -rf build
echo "==> 完成。若手机提示不受信任：设置 > 通用 > VPN与设备管理 > 信任开发者证书"
