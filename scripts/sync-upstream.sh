#!/usr/bin/env bash
# 安全同步上游：先展示上游新增提交与完整 Diff，人工确认后才合并；
# 合并后自动把升级上来的配置里的上游 raw 链接重新改写为自己仓库的链接。
set -euo pipefail
cd "$(dirname "$0")/.."

UPSTREAM_REMOTE="upstream"
BRANCH="main"
REVIEW_FILE="upstream-review.diff"

CONFIG_FILES=(
  loon/arknights-ios-bilibili.plugin
  quantumultx/arknights-ios-bilibili.conf
  shadowrocket/arknights-ios-bilibili.sgmodule
  proxypin/arknights-ios-bilibili.json
)

echo "== 1/4 获取上游更新 =="
git fetch "$UPSTREAM_REMOTE" --prune

if ! git rev-parse --verify --quiet "${UPSTREAM_REMOTE}/${BRANCH}" >/dev/null; then
  echo "找不到 ${UPSTREAM_REMOTE}/${BRANCH} 分支" >&2
  exit 1
fi

BASE="$(git merge-base HEAD "${UPSTREAM_REMOTE}/${BRANCH}")"
if git diff --quiet "$BASE" "${UPSTREAM_REMOTE}/${BRANCH}"; then
  echo "上游没有新提交，无需同步。"
  exit 0
fi

echo
echo "== 2/4 上游新增提交 =="
git log --oneline --no-merges "${BASE}..${UPSTREAM_REMOTE}/${BRANCH}"

echo
echo "== 3/4 上游变更 Diff（请逐项审核，重点看脚本中的域名、请求目标、凭据处理）=="
git --no-pager diff --stat "$BASE" "${UPSTREAM_REMOTE}/${BRANCH}"
git --no-pager diff "$BASE" "${UPSTREAM_REMOTE}/${BRANCH}" | tee "$REVIEW_FILE"

echo
read -r -p "以上变更已人工核对无误？确认合并请输入 y [y/N] " answer
case "$answer" in
  y|Y|yes|YES) ;;
  *) echo "已取消，未做任何更改。完整 Diff 已保存到 ${REVIEW_FILE}"; exit 1 ;;
esac

echo
echo "== 4/4 合并 =="
if ! git merge --no-edit "${UPSTREAM_REMOTE}/${BRANCH}"; then
  echo "出现合并冲突，尝试对配置文件自动采用上游版本（随后会重新改写 raw 链接）..."
  UNMERGED="$(git diff --name-only --diff-filter=U)"
  for f in "${CONFIG_FILES[@]}"; do
    if printf '%s\n' "$UNMERGED" | grep -qxF "$f"; then
      git checkout --theirs -- "$f"
      git add -- "$f"
      echo "已采用上游版本: $f"
    fi
  done
  if [ -n "$(git diff --name-only --diff-filter=U)" ]; then
    echo "以下文件存在无法自动处理的冲突，请手动解决后运行 git commit 和 scripts/replace-urls.sh：" >&2
    git diff --name-only --diff-filter=U >&2
    exit 2
  fi
  git commit --no-edit
fi

bash scripts/replace-urls.sh

if ! git diff --quiet -- "${CONFIG_FILES[@]}"; then
  git add -- "${CONFIG_FILES[@]}"
  git commit -m "sync: rewrite raw URLs to own repo"
  echo "已提交 raw 链接改写。"
fi

rm -f "$REVIEW_FILE"
echo
echo "同步完成。请再核对 git log -1 --stat 与 git show，确认无误后推送:"
echo "  git push origin main"
