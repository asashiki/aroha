#!/usr/bin/env bash
# Installs the pinned XcodeGen release into <dir> (once; verified against sha256) and prints its binary path.
#
# Usage: Tools/install_xcodegen.sh <dir>
#   "$(Tools/install_xcodegen.sh ~/.cache)" generate
set -euo pipefail
version=2.46.0
sha256=4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806

dir="${1:?usage: $0 <dir>}/xcodegen-$version"
complete() {
  [[ -f "$dir/.files" ]] || return 1
  while IFS= read -r file; do
    [[ -f "$dir/$file" ]] || return 1
  done < "$dir/.files"
}
if ! complete; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL --retry 3 --max-time 300 -o "$tmp/xcodegen.zip" \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
  echo "$sha256  $tmp/xcodegen.zip" | shasum -a 256 -c - > /dev/null
  unzip -q "$tmp/xcodegen.zip" -d "$tmp"
  rm -rf "$dir"
  mkdir -p "$(dirname "$dir")"
  mv "$tmp/xcodegen" "$dir"
  (cd "$dir" && find . -type f ! -name .files | sort > .files)
fi
echo "$dir/bin/xcodegen"
