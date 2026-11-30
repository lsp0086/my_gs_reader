#!/usr/bin/env bash
# 在 Linux 上构建并安装为桌面应用：应用本体 + hicolor 图标 + 应用菜单入口。
#
# 用法：
#   ./scripts/install_linux.sh                 # 安装到 ~/.local（无需 root）
#   sudo ./scripts/install_linux.sh /usr/local # 安装到系统范围
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PREFIX="${1:-$HOME/.local}"
APP_ID="com.gsreader.gs_reader"

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64) ARCH="x64" ;;
  aarch64 | arm64) ARCH="arm64" ;;
  *) echo "不支持的架构：$ARCH" >&2; exit 1 ;;
esac

echo "==> flutter build linux --release ($ARCH)"
flutter build linux --release

BUNDLE="$ROOT/build/linux/$ARCH/release/bundle"
[ -d "$BUNDLE" ] || { echo "未找到构建产物 $BUNDLE" >&2; exit 1; }

echo "==> 安装应用到 $PREFIX/share/gs_reader"
INSTALL_DIR="$PREFIX/share/gs_reader"
mkdir -p "$INSTALL_DIR" "$PREFIX/bin"
rm -rf "$INSTALL_DIR"/*
cp -r "$BUNDLE/." "$INSTALL_DIR/"
ln -sf "$INSTALL_DIR/gs_reader" "$PREFIX/bin/gs_reader"

echo "==> 安装图标到 hicolor"
ICON_SRC="$ROOT/linux/icons"
for size in 512 256 128 64 48 32; do
  dir="$PREFIX/share/icons/hicolor/${size}x${size}/apps"
  mkdir -p "$dir"
  cp "$ICON_SRC/gs_reader_icon_${size}.png" "$dir/$APP_ID.png"
done
mkdir -p "$PREFIX/share/icons/hicolor/scalable/apps"
cp "$ICON_SRC/gs_reader_icon.svg" "$PREFIX/share/icons/hicolor/scalable/apps/$APP_ID.svg"

echo "==> 写入桌面入口"
mkdir -p "$PREFIX/share/applications"
sed "s|^Exec=.*|Exec=$PREFIX/bin/gs_reader|" "$ROOT/linux/gs_reader.desktop" \
  > "$PREFIX/share/applications/$APP_ID.desktop"

# 刷新缓存（无对应工具时静默跳过）
update-desktop-database "$PREFIX/share/applications" 2>/dev/null || true
gtk-update-icon-cache -f -t "$PREFIX/share/icons/hicolor" 2>/dev/null || true

echo "完成：应用菜单搜索「古诗词典」，或直接运行 gs_reader"
echo "卸载：rm -rf $INSTALL_DIR $PREFIX/bin/gs_reader $PREFIX/share/applications/$APP_ID.desktop"
echo "      rm -rf $PREFIX/share/icons/hicolor/*/apps/$APP_ID.png $PREFIX/share/icons/hicolor/scalable/apps/$APP_ID.svg"
