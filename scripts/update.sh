#!/usr/bin/env bash
# Pulse 自更新（由 App 内「更新」按钮调用，也可手动运行）
#   update.sh --check [已安装版本的提交号]  输出：第一行为可更新的提交数，之后是提交摘要
#   update.sh --apply [目标.app]  拉取 + 构建 + 覆盖安装到目标路径（默认 build/Pulse.app）
# PR 合并后，如果当前还在功能分支上，会自动切换到 main 跟踪。
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:${PATH:-}"
export GIT_TERMINAL_PROMPT=0

git fetch --quiet --prune origin

branch="$(git rev-parse --abbrev-ref HEAD)"
# 决定跟踪哪个分支：main 上已有代码（PR 已合并）时，从功能分支切到 main
if [[ "$branch" != "main" ]] && git cat-file -e origin/main:Package.swift 2>/dev/null; then
  ref="origin/main"
  switch_to_main=1
elif git rev-parse -q --verify '@{u}' >/dev/null; then
  ref='@{u}'
  switch_to_main=0
else
  ref="origin/main"
  switch_to_main=1
fi

case "${1:-}" in
  --check)
    # 源码可能已拉到最新版，但正在运行的 App 仍是旧版。
    base=HEAD
    installed="${2:-}"
    if [[ "$installed" =~ ^[0-9a-f]{40}$ ]] &&
       [[ "$(git cat-file -t "$installed" 2>/dev/null)" == commit ]] &&
       git merge-base --is-ancestor "$installed" "$ref"; then
      base="$installed"
    fi
    git rev-list --count "$base..$ref"
    git log -5 --format='%s' "$base..$ref"
    ;;
  --apply)
    target="${2:-}"
    if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
      echo "源码目录有未提交的修改，已停止更新：$(pwd)" >&2
      exit 2
    fi
    echo "▸ 拉取更新…"
    if [[ "$switch_to_main" == 1 ]]; then
      git checkout -q -B main origin/main
      git branch -q -u origin/main
    else
      git merge --ff-only -q "$ref"
    fi
    echo "▸ 构建中（约 1 分钟）…"
    ./scripts/build.sh
    if [[ -n "$target" && "$(cd "$(dirname "$target")" && pwd)/$(basename "$target")" != "$(pwd)/build/Pulse.app" ]]; then
      echo "▸ 安装到 $target"
      rm -rf "$target"
      cp -R build/Pulse.app "$target"
    fi
    echo "▸ 完成"
    ;;
  *)
    echo "用法：$0 --check [已安装版本的提交号] | --apply [目标.app]" >&2
    exit 1
    ;;
esac
