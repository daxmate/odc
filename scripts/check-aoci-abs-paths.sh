#!/usr/bin/env bash
#
# check-aoci-abs-paths.sh — AOCI 认知索引「机器绝对路径」守卫
#
# 根因：索引曾在一台机器的隔离 worktree 里生成，目录段标题把段根写死成生成机的
#     ===/Users/<user>/codes/<repo>/.worktrees/<name>/SomeDir/===
# 绝对路径；worktree 一删，索引里所有段根就指向不存在的路径，检索结果与磁盘对不上。
# 修法：在索引所属仓库根跑 `aoci index relocate`，把段根统一改写为中性根：
#     ===/<repository>/SomeDir/===
# 本脚本守这条线：以后任何人把机器绝对路径写回索引，本地 preflight 与 CI 立刻红。
#
# 用法：
#   scripts/check-aoci-abs-paths.sh              # 仓库根 = git rev-parse --show-toplevel
#   scripts/check-aoci-abs-paths.sh --repo DIR   # 显式指定仓库根（测试用）
#
# 检查对象（存在才查）：aoci.txt、aoci.meta.txt、aoci.code.txt
#   1) 机器绝对路径：/Users/ /home/ /private/ /Volumes/ /tmp/ 以及 Windows 盘符 X:\
#   2) 段标题行（以 === 开头）必须是 ===/<repository>/... 的中性形式
#
# 退出码：0 = 干净（或没有 aoci.txt，跳过）；1 = 命中；2 = 用法错误
# 只读：不修改任何索引文件。
set -euo pipefail

REPO_ROOT=""

usage() {
  sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --repo)
      [ $# -ge 2 ] || { echo "❌ --repo 需要一个目录参数" >&2; exit 2; }
      REPO_ROOT="$2"
      shift 2
      ;;
    --repo=*)
      REPO_ROOT="${1#--repo=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "❌ 未知参数：$1（可用：--repo DIR、--help）" >&2
      exit 2
      ;;
  esac
done

if [ -z "$REPO_ROOT" ]; then
  REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
    echo "❌ 当前目录不在 git 仓库内；用 --repo DIR 指定仓库根" >&2
    exit 2
  }
fi

[ -d "$REPO_ROOT" ] || { echo "❌ 仓库根不是目录：$REPO_ROOT" >&2; exit 2; }

if [ ! -f "$REPO_ROOT/aoci.txt" ]; then
  echo "skip：$REPO_ROOT 下没有 aoci.txt（未启用 AOCI 认知索引），跳过检查"
  exit 0
fi

FILES=()
for name in aoci.txt aoci.meta.txt aoci.code.txt; do
  if [ -f "$REPO_ROOT/$name" ]; then
    FILES+=("$REPO_ROOT/$name")
  fi
done

# 机器绝对路径（词边界收窄：避免把 https://example.com/home/ 这类 URL 误判成机器路径）
ABS_RE='(^|[^[:alnum:]._-])(/Users/|/home/|/private/|/Volumes/|/tmp/)'
WIN_RE='(^|[^[:alnum:]])[A-Za-z]:\\'
# 段标题合法前缀：grep -n 的 "行号:" 之后必须紧跟中性根
HEADER_OK_RE='^[0-9]+:===/<repository>/'

tmp="$(mktemp "${TMPDIR:-/tmp}/aoci-abs-paths.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

for f in "${FILES[@]}"; do
  # 1) 机器绝对路径
  grep -nE "$ABS_RE|$WIN_RE" "$f" | sed "s|^|$f:|" >> "$tmp" || true
  # 2) 段标题必须是中性根 ===/<repository>/...
  grep -nE '^===' "$f" | grep -vE "$HEADER_OK_RE" | sed "s|^|$f:|" >> "$tmp" || true
done

if [ -s "$tmp" ]; then
  echo "❌ AOCI 索引里发现机器绝对路径 / 非中性段根：" >&2
  awk '!seen[$0]++ { print "  " $0 }' "$tmp" >&2
  cat >&2 <<'HINT'

命中行格式为 文件:行号:原文。修复（在索引所属仓库根执行）：
  cd <repo>
  aoci index relocate    # 段根统一改写为 ===/<repository>/...，并回执写进 Meta
改完重跑本脚本确认。
HINT
  exit 1
fi

echo "✅ AOCI 索引无机器绝对路径"
exit 0
