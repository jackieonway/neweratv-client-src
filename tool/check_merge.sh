#!/usr/bin/env bash
set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }

# 按事件、分支和提交核对最近一次运行，避免旧提交的验证结果被沿用。
require_run() {
  local branch=$1 sha=$2 event=$3 result
  result=$(gh api -X GET "repos/$GITHUB_REPOSITORY/actions/workflows/ci.yml/runs" \
    -f branch="$branch" -f head_sha="$sha" -f event="$event" -F per_page=1 \
    --jq '.workflow_runs[0].conclusion // "pending"')
  [[ "$result" == success ]] || fail "$branch $sha 的 $event 验证尚未通过"
}

if [[ "$GITHUB_EVENT_NAME" == workflow_dispatch ]]; then
  [[ "$GITHUB_REF" == refs/heads/dev && "$DEPLOYED_SHA" == "$GITHUB_SHA" ]] ||
    fail "仅可确认 dev 当前提交的部署验证"
  require_run dev "$GITHUB_SHA" push
  exit 0
fi

if [[ "$GITHUB_BASE_REF" == dev ]]; then
  case "$GITHUB_HEAD_REF" in
    feature/*|fix/*) exit 0 ;;
    *) fail "请从 feature 或 fix 分支合入 dev" ;;
  esac
fi

[[ "$GITHUB_BASE_REF" == main && "$SOURCE_REPO" == "$GITHUB_REPOSITORY" ]] ||
  fail "稳定版只接受本仓库分支"
require_run "$GITHUB_HEAD_REF" "$HEAD_SHA" push
case "$GITHUB_HEAD_REF" in
  dev)
    require_run dev "$HEAD_SHA" workflow_dispatch
    ;;
  fix/*)
    git merge-base --is-ancestor "$BASE_SHA" "$HEAD_SHA" ||
      fail "请从最新 main 整理修复分支，再重新验证"
    [[ $(git rev-list --count --merges "$BASE_SHA..$HEAD_SHA") == 0 ]] ||
      fail "稳定版修复分支不能合入其他分支的变更"
    dev=$(git rev-parse refs/remotes/origin/dev)
    git merge-base --is-ancestor "$HEAD_SHA" "$dev" ||
      fail "请先将同一修复提交合入 dev 验证"
    require_run dev "$dev" push
    ;;
  *) fail "只有 dev 或完成双重验证的 fix 分支可以合入 main" ;;
esac
