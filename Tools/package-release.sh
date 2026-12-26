#!/bin/bash
# Stage a release: take the app GitHub built from this commit, pack it and sign the update.
# The build needs no key and runs in .github/workflows/release-build.yml. The signing key never leaves this Mac.
# Publishing is deliberately separate.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=asashiki/aroha
# A release must be exactly one commit. Files that only exist on this Mac are how the models went missing.
dirty=$(git status --porcelain --untracked-files=no; git ls-files --others --exclude-standard App Sources Resources modules)
if [[ -n "$dirty" ]]; then
  printf 'Commit or remove these first:\n%s\n' "$dirty" >&2
  exit 1
fi
commit=$(git rev-parse HEAD)
run=$(gh run list -R "$repo" --workflow release-build.yml --branch main --commit "$commit" --status success \
  --limit 1 --json databaseId --jq '.[0].databaseId // empty')
if [[ -z "$run" ]]; then
  echo "GitHub has no finished Release build of $commit on main. Push it and wait for the workflow." >&2
  exit 1
fi

mkdir -p build
tmp=$(mktemp -d "$PWD/build/pack.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
gh run download "$run" -R "$repo" --name "Aroha-macOS-$commit" --dir "$tmp/download"
mkdir "$tmp/volume" "$tmp/assets"
ditto -x -k "$tmp"/download/Aroha-*.zip "$tmp/volume"

app="$tmp/volume/Aroha.app"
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
ln -s /Applications "$tmp/volume/Applications"
# The installer carries transmission-daemon (GPL), so its complete source is released beside it: the official
# archive, our patch and the script that builds it.
source_name=transmission-4.1.5.tar.xz
source_sha=187b86e72850fad36d0cc29ec8a7e7983668c497c674c09247be881efe386105
source_url="https://github.com/transmission/transmission/releases/download/4.1.5/$source_name"
source_file="build/$source_name"
if ! echo "$source_sha  $source_file" | shasum -a 256 -c - > /dev/null 2>&1; then
  curl -fsSL -o "$tmp/$source_name" "$source_url"
  if ! echo "$source_sha  $tmp/$source_name" | shasum -a 256 -c - > /dev/null; then
    echo "$source_url does not have sha256 $source_sha" >&2
    exit 1
  fi
  mv "$tmp/$source_name" "$source_file"
fi
name="Aroha-$version-macOS-arm64.dmg"
hdiutil create -quiet -volname Aroha -format UDZO -srcfolder "$tmp/volume" "$tmp/assets/$name"
"$sparkle/generate_appcast" --account "$account" --maximum-deltas 0 \
  --download-url-prefix "https://github.com/asashiki/aroha/releases/download/v$version/" "$tmp/assets"
# Copied only now: generate_appcast would take the source archive for an update.
cp "$source_file" "$tmp/assets/$source_name"
patch_name=transmission-4.1.5-aroha.patch
script_name=build-transmission-daemon.sh
cp "Resources/transmission/$patch_name" "Tools/$script_name" "$tmp/assets/"
(
  cd "$tmp/assets"
  shasum -a 256 "$name" appcast.xml "$source_name" "$patch_name" "$script_name" > SHA256SUMS.txt
)
"$sparkle/sign_update" --account "$account" --verify "$tmp/assets/appcast.xml"
signature=$(xmllint --xpath 'string(//item[1]/enclosure/@*[local-name()="edSignature"])' "$tmp/assets/appcast.xml")
"$sparkle/sign_update" --account "$account" --verify "$tmp/assets/$name" "$signature"
echo "$commit" > "$tmp/assets/COMMIT"
mv "$tmp/assets" "$out"
echo "Staged $out. Next: Tools/publish-release.sh $out"
