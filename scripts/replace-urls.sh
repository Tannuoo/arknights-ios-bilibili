#!/usr/bin/env bash
# 将订阅/配置中的上游 raw 链接改写为自己仓库（origin）的 raw 链接，可重复执行。
set -euo pipefail
cd "$(dirname "$0")/.."

UPSTREAM_PREFIX="https://raw.githubusercontent.com/Naptila/arknights-ios-bilibili/main/"

ORIGIN_URL="$(git remote get-url origin 2>/dev/null || true)"
ORIGIN_URL="${ORIGIN_URL%/}"
if [[ "$ORIGIN_URL" =~ github\.com[:/]([^/]+)/([^/]+)$ ]]; then
  OWNER="${BASH_REMATCH[1]}"
  REPO="${BASH_REMATCH[2]%.git}"
else
  echo "无法从 origin 解析出 GitHub 仓库地址: ${ORIGIN_URL:-<未配置>}" >&2
  exit 1
fi
OWN_PREFIX="https://raw.githubusercontent.com/${OWNER}/${REPO}/main/"

if [ "$OWN_PREFIX" = "$UPSTREAM_PREFIX" ]; then
  echo "origin 就是上游仓库，无需改写。"
  exit 0
fi

FILES=(
  loon/arknights-ios-bilibili.plugin
  quantumultx/arknights-ios-bilibili.conf
  shadowrocket/arknights-ios-bilibili.sgmodule
  proxypin/arknights-ios-bilibili.json
)

changed=0
for f in "${FILES[@]}"; do
  [ -f "$f" ] || continue
  if grep -qF "$UPSTREAM_PREFIX" "$f"; then
    sed -i "s#${UPSTREAM_PREFIX}#${OWN_PREFIX}#g" "$f"
    echo "已替换: $f"
    changed=1
  fi
  if grep -qF "$UPSTREAM_PREFIX" "$f"; then
    echo "错误: $f 中仍有残留上游链接" >&2
    exit 1
  fi
  if ! grep -qF "$OWN_PREFIX" "$f"; then
    echo "警告: $f 中未找到自己仓库的链接，请检查" >&2
  fi
done

if [ "$changed" -eq 0 ]; then
  echo "所有配置已是自己仓库的链接，无需替换。"
else
  echo "完成，当前链接前缀: ${OWN_PREFIX}"
fi
