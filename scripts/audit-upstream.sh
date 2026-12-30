#!/usr/bin/env bash
# 审计上游变更 <base>..<target>：域名白名单、raw 链接归属、MITM 范围、混淆特征、凭据+网络改动、新增文件。
# 仅输出 WARN/PASS，不做任何修改。
# 退出码: 0=未发现可疑，1=有警告，2=用法错误。
set -uo pipefail
cd "$(dirname "$0")/.."

BASE="${1:-}"
TARGET="${2:-}"
if [ -z "$BASE" ] || [ -z "$TARGET" ]; then
  echo "用法: scripts/audit-upstream.sh <base> <target>" >&2
  exit 2
fi

ALLOWED_HOSTS=" wpg-api.biligame.com as.hypergryph.com ak-conf.hypergryph.com game-config.hypergryph.com ak-gs-b.hypergryph.com game.bilibili.com raw.githubusercontent.com fastly.jsdelivr.net gcore.jsdelivr.net cdn.jsdelivr.net github.com www.w3.org dl.naptila.cc fsf.org gnu.org "
ALLOWED_MITM=" ak-conf.hypergryph.com game-config.hypergryph.com as.hypergryph.com wpg-api.biligame.com "
UPSTREAM_REPO="Naptila/arknights-ios-bilibili"

OWN_REPO="__none__"
ORIGIN_URL="$(git remote get-url origin 2>/dev/null || true)"
ORIGIN_URL="${ORIGIN_URL%/}"
if [[ "$ORIGIN_URL" =~ github\.com[:/]([^/]+)/([^/]+)$ ]]; then
  OWN_REPO="${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}"
fi

WARN_COUNT=0
warn() { WARN_COUNT=$((WARN_COUNT + 1)); echo "  [WARN] $*"; }

changed="$(git diff --name-only --diff-filter=ACMR "$BASE" "$TARGET")"
if [ -z "$changed" ]; then
  echo "没有文件内容变更。"
fi

while IFS= read -r f; do
  [ -n "$f" ] || continue
  git cat-file -e "${TARGET}:${f}" 2>/dev/null || continue
  content="$(git show "${TARGET}:${f}")"
  echo "* $f"

  # 1) URL 域名白名单
  while IFS= read -r host; do
    [ -n "$host" ] || continue
    host_lc="$(printf '%s' "$host" | tr 'A-Z' 'a-z')"
    case "$ALLOWED_HOSTS" in
      *" $host_lc "*) ;;
      *) warn "$f: 非白名单域名 https://$host" ;;
    esac
  done < <(printf '%s\n' "$content" | grep -oE 'https?://[A-Za-z0-9._:-]+' | sed -E 's#^https?://##; s#:[0-9]+$##' | sort -u)

  # 2) raw.githubusercontent.com 链接只允许指向上游仓库或本仓库
  while IFS= read -r rr; do
    [ -n "$rr" ] || continue
    case "$rr" in *'$'*|*'{'*) continue ;; esac
    if [ "$rr" != "$UPSTREAM_REPO" ] && [ "$rr" != "$OWN_REPO" ]; then
      warn "$f: raw 链接指向第三方仓库 $rr"
    fi
  done < <(printf '%s\n' "$content" | grep -oE 'raw\.githubusercontent\.com/[^/"'"'"'[:space:]]+/[^/"'"'"'[:space:]]+' | sed 's#^raw\.githubusercontent\.com/##' | sort -u)

  # 2b) jsDelivr 镜像链接同样只允许指向上游仓库或本仓库
  while IFS= read -r jr; do
    [ -n "$jr" ] || continue
    case "$jr" in *'$'*|*'{'*) continue ;; esac
    if [ "$jr" != "$UPSTREAM_REPO" ] && [ "$jr" != "$OWN_REPO" ]; then
      warn "$f: jsDelivr 链接指向第三方仓库 $jr"
    fi
  done < <(printf '%s\n' "$content" | grep -oE '(fastly|gcore|cdn)\.jsdelivr\.net/gh/[^/@[:space:]"'"'"']+/[^/@[:space:]"'"'"']+@' | sed -E 's#^[a-z]+\.jsdelivr\.net/gh/##; s#@$##' | sort -u)

  # 3) hostname / MITM 拦截范围
  while IFS= read -r hline; do
    case "$hline" in
      *hostname*=*)
        hosts="$(printf '%s' "${hline#*=}" | sed 's/%APPEND%//g; s/[,;"]/ /g')"
        for h in $hosts; do
          h_lc="$(printf '%s' "$h" | tr 'A-Z' 'a-z')"
          [ -z "$h_lc" ] && continue
          case "$ALLOWED_MITM" in
            *" $h_lc "*) ;;
            *) warn "$f: hostname/MITM 范围出现非白名单主机 $h" ;;
          esac
        done
        ;;
    esac
  done < <(printf '%s\n' "$content" | grep -E '^[[:space:]]*hostname[[:space:]]*=')

  # 4) 混淆特征
  if printf '%s\n' "$content" | grep -qE '\beval[[:space:]]*\(|\batob[[:space:]]*\(|\bnew[[:space:]]+Function\b|\bfromCharCode[[:space:]]*\(|\bunescape[[:space:]]*\('; then
    warn "$f: 出现 eval/atob/Function/fromCharCode/unescape 等混淆特征"
  fi
  if printf '%s\n' "$content" | grep -qE '[A-Za-z0-9+/]{160,}={0,2}'; then
    warn "$f: 出现 160+ 字符的疑似 base64 长串"
  fi
  if printf '%s\n' "$content" | grep -qE '[0-9a-fA-F]{120,}'; then
    warn "$f: 出现 120+ 字符的疑似 hex 长串"
  fi
  if printf '%s\n' "$content" | grep -qE '(\\x[0-9a-fA-F]{2}){20,}'; then
    warn "$f: 出现连续 \\xNN 转义特征"
  fi

  # 5) 新增代码同时出现凭据与网络请求
  added="$(git diff -U0 "$BASE" "$TARGET" -- "$f" | grep '^+' | grep -v '^+++' || true)"
  if [ -n "$added" ]; then
    if printf '%s\n' "$added" | grep -qE 'access_key|accessKey|access_token|cred\b|extension' \
       && printf '%s\n' "$added" | grep -qE 'fetchDirect|fetchText|httpClient|\$task\.fetch|\$httpClient|\bfetch[[:space:]]*\('; then
      warn "$f: 新增代码同时涉及凭据与网络请求，请核对凭据去向"
    fi
  fi
done <<< "$changed"

# 6) 新增文件
while IFS=$'\t' read -r st f; do
  [ "$st" = "A" ] || continue
  case "$f" in
    LICENSE|README.md) ;;
    *) warn "新增文件: $f" ;;
  esac
done < <(git diff --name-status --diff-filter=A "$BASE" "$TARGET")

echo
if [ "$WARN_COUNT" -gt 0 ]; then
  echo "审计结果: 发现 $WARN_COUNT 项警告，必须逐条人工核对。"
  exit 1
fi
echo "审计结果: 未发现可疑模式 (PASS)。"
exit 0
