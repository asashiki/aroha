#!/bin/bash
# Publish a build staged by Tools/package-release.sh as a GitHub release.
#   Tools/publish-release.sh build/v2.1.0-12            run every check, print the title and the notes
#   Tools/publish-release.sh build/v2.1.0-12 --publish  the same, then create the release
# Every installed copy with automatic updates on downloads it. Publish only after the maintainer approved this version.
set -euo pipefail
cd "$(dirname "$0")/.."
stage=${1:?usage: $0 build/v<version>-<build> [--publish]}
repo=asashiki/aroha
fail() { echo "Not published: $*" >&2; exit 1; }

[[ "$(basename "$stage")" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)-[0-9]+$ ]] || fail "$stage is not a staged release"
version=${BASH_REMATCH[1]}
title="Aroha $version"
dmg="Aroha-$version-macOS-arm64.dmg"

# The changelog section is the release description: one source, one format.
changes=$(awk -v version="$version" '/^## /{ on = ($2 == version); next } on' CHANGELOG.md | sed '/./,$!d')
[[ -n "$changes" ]] || fail "CHANGELOG.md has no section for $version"
notes="$changes

---

下载 [$dmg](https://github.com/$repo/releases/download/v$version/$dmg)，适用于 Apple 芯片的 Mac，需要 macOS 14 或更新版本。已安装 2.0.3 或更新版本时，可以在「设置 → 关于」里更新。安装包没有经过苹果公证，第一次打开请看[安装说明](https://github.com/$repo#readme)。"
printf '%s\n\n%s\n\n' "$title" "$notes"

(cd "$stage" && shasum -a 256 -c SHA256SUMS.txt > /dev/null) || fail "the files changed after packaging"
source_name=transmission-4.1.5.tar.xz
source_sha=187b86e72850fad36d0cc29ec8a7e7983668c497c674c09247be881efe386105
(cd "$stage" && echo "$source_sha  $source_name" | shasum -a 256 -c - > /dev/null 2>&1) ||
  fail "$stage lacks the official source of the bundled transmission-daemon ($source_name), package it again"
patch_name=transmission-4.1.5-aroha.patch
script_name=build-transmission-daemon.sh
cmp -s "$stage/$patch_name" "Resources/transmission/$patch_name" && cmp -s "$stage/$script_name" "Tools/$script_name" ||
  fail "$stage lacks our patch for transmission-daemon or the script that builds it, package it again"
[[ -s "$stage/COMMIT" ]] || fail "$stage does not say which commit it was built from, package it again"
commit=$(<"$stage/COMMIT")
[[ "$commit" == "$(git rev-parse HEAD)" ]] || fail "the build comes from $commit, not from the current commit"
git fetch --quiet origin main
[[ "$commit" == "$(git rev-parse origin/main)" ]] || fail "push main first"
ci=$(gh run list -R "$repo" --workflow ci.yml --commit "$commit" --limit 1 --json conclusion --jq '.[0].conclusion // "missing"')
[[ "$ci" == success ]] || fail "CI for $commit is: $ci"
if gh release view "v$version" -R "$repo" > /dev/null 2>&1; then fail "v$version already exists"; fi

if [[ "${2:-}" != --publish ]]; then
  echo "All checks passed. Add --publish to release it."
  exit 0
fi
gh release create "v$version" -R "$repo" --target "$commit" --title "$title" --notes "$notes" \
  "$stage/$dmg" "$stage/$source_name" "$stage/$patch_name" "$stage/$script_name" "$stage/appcast.xml" "$stage/SHA256SUMS.txt"
