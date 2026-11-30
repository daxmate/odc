#!/usr/bin/env bash
#
# check-aoci-abs-paths.sh — AOCI 认知索引结构位守卫（段根 / 身份引用）
#
# 根因：AOCI 索引若在隔离 worktree 里生成，目录段标题会把段根写死成生成机的
# 绝对路径，例如 ===/Users/<user>/codes/<repo>/.worktrees/<wt>/Sources/===。
# 那个 worktree 一删，索引里所有段根都指向不存在的路径，检索结果与磁盘对不上。
# 唯一修法是在索引所属仓库根执行：aoci index relocate
#          → 段根统一改写为中性根 ===/<repository>/...
#
# 守卫范围（只查结构位，避免叙述性正文里的路径示例被误判）：
#   1) 段标题行（^===）：必须是 ===/<repository>/...，不得含机器绝对路径；
#   2) R 身份引用：不得以 / 开头，必须是 code:<仓库相对路径>。
#   叙述性字段（F/A/S）里引用 /tmp/... 或 /Users/<user>/ 这类示例不视为违规。
#
# 用法：
#   scripts/check-aoci-abs-paths.sh              # 仓库根 = git rev-parse --show-toplevel
#   scripts/check-aoci-abs-paths.sh --repo DIR   # 指定仓库根（测试用）
#
# 退出码：0 = 干净（或没有 aoci.txt，跳过）；1 = 命中；2 = 用法错误
# 只读：不修改任何索引文件。
set -euo pipefail

REPO_ROOT=""

usage() {
  sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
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
  [ -f "$REPO_ROOT/$name" ] && FILES+=("$REPO_ROOT/$name")
done

# 段标题合法前缀（grep -n 的 "行号:" 之后必须紧跟中性根）
HEADER_OK_RE='^[0-9]+:===/<repository>/'
# 段标题里出现的机器绝对路径
ABS_PATH_RE='(^|[^[:alnum:]._-])(/Users/|/home/|/private/|/Volumes/|/tmp/|[A-Za-z]:\\\\)'
# R 身份引用以 / 开头，或 code: 后面直接跟机器绝对路径
ABS_REF_RE='(code:/(Users|home|private|Volumes|tmp)/)|((^|[|[:space:]])R:[[:space:]]*/)'

tmp="$(mktemp "${TMPDIR:-/tmp}/aoci-abs-paths.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

for f in "${FILES[@]}"; do
  # 1) 段标题必须使用中性根
  grep -nE '^===' "$f" | grep -vE "$HEADER_OK_RE" | sed "s|^|$f:|" >> "$tmp" || true
  # 2) 段标题不得含机器绝对路径
  grep -nE '^===' "$f" | grep -E "$ABS_PATH_RE" | sed "s|^|$f:|" >> "$tmp" || true
  # 3) R 身份引用不得为绝对路径
  grep -nE "$ABS_REF_RE" "$f" | sed "s|^|$f:|" >> "$tmp" || true
done

if [ -s "$tmp" ]; then
  echo "❌ AOCI 索引结构位命中的绝对路径 / 非中性段根：" >&2
  awk '!seen[$0]++ { print "  " $0 }' "$tmp" >&2
  cat >&2 <<'HINT'

命中行格式为 文件:行号:原文。修复（在索引所属仓库根执行）：
  cd <repo>
  aoci index relocate    # 段根统一改写为 ===/<repository>/...，并回执写进 Meta
改完重跑本脚本确认。
HINT
  exit 1
fi

echo "✅ AOCI 索引结构位干净（段根中性、R 引用相对）"
exit 0
