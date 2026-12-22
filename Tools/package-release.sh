#!/bin/bash
# Stage a local release. Publishing is deliberately separate.
set -euo pipefail
cd "$(dirname "$0")/.."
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
[[ "$account" == win.aroha.player2 && -d "$app/Contents/Frameworks/Sparkle.framework" ]]
bash Tools/verify-release-engine.sh "$app"
# Missing models silently fall back to GPU shaders even when playback succeeds.
for model in {M5,ArtCNN}_{720,1080}.mlmodelc; do
  for file in coremldata.bin analytics/coremldata.bin metadata.json model.mil weights/weight.bin; do
    resource="Resources/Neural/$model/$file"
    if [[ ! -s "$resource" ]] || ! cmp -s "$resource" "$app/Contents/$resource"; then
      echo "Missing or mismatched Core ML resource: $resource" >&2
      exit 1
    fi
  done
done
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
mv "$tmp/assets" "$out"
echo "Stage ready for GitHub release v$version in $out"
