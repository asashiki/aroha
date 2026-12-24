#!/bin/bash
# Stage a local release. Publishing is deliberately separate.
set -euo pipefail
cd "$(dirname "$0")/.."
# Building with the local engine rewrites the pins. A release uses the committed ones.
if ! git diff --quiet HEAD -- Package.resolved; then
  echo 'Restoring the committed Package.resolved'
  git checkout --quiet HEAD -- Package.resolved
fi
# A release must be exactly one commit. Files that only exist on this Mac are how the models went missing.
dirty=$(git status --porcelain --untracked-files=no; git ls-files --others --exclude-standard App Sources Resources modules)
if [[ -n "$dirty" ]]; then
  printf 'Commit or remove these first:\n%s\n' "$dirty" >&2
  exit 1
fi
if [[ "${1:-}" != --built ]]; then
  bash Tools/build.sh Release
fi

app=.dd/Build/Products/Release/Aroha.app
sparkle=.dd/SourcePackages/artifacts/sparkle/Sparkle/bin
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
account=$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")
pub=$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
[[ "$account" == win.aroha.player2 ]]
if ! grep -q "^## $version " CHANGELOG.md; then
  echo "CHANGELOG.md has no section for $version" >&2
  exit 1
fi
bash Tools/verify-release-engine.sh "$app"
bash Tools/check-bundle.sh "$app"
if [[ "$("$sparkle/generate_keys" --account "$account" -p)" != "$pub" ]]; then
  echo 'Missing or mismatched Sparkle signing key for this bundle.' >&2
  exit 1
fi
codesign --verify --deep --strict "$app"

out="build/v$version-$build"
if [[ -e "$out" ]]; then
  echo "Staged release already exists at $out" >&2
  exit 1
fi
mkdir -p build
tmp=$(mktemp -d "$PWD/build/pack.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/volume" "$tmp/assets"
ditto "$app" "$tmp/volume/Aroha.app"
ln -s /Applications "$tmp/volume/Applications"
name="Aroha-$version-macOS-arm64.dmg"
hdiutil create -quiet -volname Aroha -format UDZO -srcfolder "$tmp/volume" "$tmp/assets/$name"
"$sparkle/generate_appcast" --account "$account" --maximum-deltas 0 \
  --download-url-prefix "https://github.com/asashiki/aroha/releases/download/v$version/" "$tmp/assets"
(
  cd "$tmp/assets"
  shasum -a 256 "$name" appcast.xml > SHA256SUMS.txt
)
"$sparkle/sign_update" --account "$account" --verify "$tmp/assets/appcast.xml"
signature=$(xmllint --xpath 'string(//item[1]/enclosure/@*[local-name()="edSignature"])' "$tmp/assets/appcast.xml")
"$sparkle/sign_update" --account "$account" --verify "$tmp/assets/$name" "$signature"
git rev-parse HEAD > "$tmp/assets/COMMIT"
mv "$tmp/assets" "$out"
echo "Staged $out. Next: Tools/publish-release.sh $out"
