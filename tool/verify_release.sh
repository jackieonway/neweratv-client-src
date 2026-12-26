#!/usr/bin/env bash
# 核对新标签的指向、版本、更新日志和 main 验证结果。
set -euo pipefail
tag=$GITHUB_REF_NAME
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo '版本标签格式须为 vX.Y.Z'; exit 1; }
ref="refs/tags/$tag"
sha=$(git rev-parse "$ref^{commit}")
test "$(git rev-parse HEAD)" = "$sha"
test "$(git rev-parse refs/remotes/origin/main)" = "$sha"
test "$(gh api "repos/$GITHUB_REPOSITORY/commits/main" --jq .sha)" = "$sha"
result=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/ci.yml/runs?branch=main&head_sha=$sha&event=push&per_page=1" \
  --jq '.workflow_runs[0].conclusion')
[[ "$result" == success ]] || { echo 'main 的验证未通过或仍在运行'; exit 1; }
version=${tag#v}
test "$(awk '/^version:/ {split($2,a,"[+]");print a[1]}' pubspec.yaml)" = "$version"
grep -Fxq "const _appVersion = '$version';" lib/features/settings/settings_page.dart
awk -v heading="## $tag" '/^## / {keep=($0==heading);next} keep {print}' RELEASE_NOTES.md > release.md
grep -q '[^[:space:]]' release.md
printf '\n[源码标签](https://github.com/%s/tree/%s) · [安装说明](https://github.com/%s#安装)\n' \
  "$GITHUB_REPOSITORY" "$tag" "$PUBLIC_REPO" >> release.md
printf 'sha=%s\nversion=%s\n' "$sha" "$version" >> "$GITHUB_OUTPUT"
