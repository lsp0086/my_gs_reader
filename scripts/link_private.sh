#!/bin/bash
# 关联相邻的私有仓库 ../my_gs_reader-private（换机器/重克隆公开仓库后跑一次）。
# 建三个软链：native、lib/remote/server_config.dart、cloudflare/.dev.vars
set -euo pipefail
cd "$(dirname "$0")/.."

PRIVATE=../my_gs_reader-private
[ -d "$PRIVATE/native" ] || {
  echo "缺少 $PRIVATE/native：先把私有仓库克隆到相邻目录（GitHub private）。"
  exit 1
}

PRIVATE_ABS=$(cd "$PRIVATE" && pwd)
ln -sfn "$PRIVATE_ABS/native" native
ln -sfn "$PRIVATE_ABS/server_config.dart" lib/remote/server_config.dart
ln -sfn "$PRIVATE_ABS/.dev.vars" cloudflare/.dev.vars

echo "软链完成：native / lib/remote/server_config.dart / cloudflare/.dev.vars"
echo "下一步：bash native/build.sh 构建 host 端动态库（打包器 / flutter test 用）"