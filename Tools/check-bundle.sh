#!/bin/bash
# Compare every bundled resource with its source file.
#   Tools/check-bundle.sh <Aroha.app>
# A missing resource never fails at run time, the player quietly falls back to something slower:
# v2.0.0 to v2.0.6 shipped without the Core ML models that way.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:?usage: $0 <Aroha.app>}
fail() { echo "Bundle check failed: $*" >&2; exit 1; }

helper="$app/Contents/Helpers/transmission-daemon"
[[ -x "$helper" ]] || fail "transmission-daemon is missing from Contents/Helpers"
codesign --verify --strict "$helper" || fail "transmission-daemon is not validly signed"
reported=$("$helper" --version 2>&1) || fail "transmission-daemon does not run: $reported"
[[ "$reported" == *" 4.1.5 "* ]] || fail "transmission-daemon is not 4.1.5: $reported"
linked=$(otool -L "$helper" | awk 'NR > 1 && $1 !~ /^(\/usr\/lib\/|\/System\/Library\/)/ { print $1 }')
[[ -z "$linked" ]] || fail "transmission-daemon links outside the system: $linked"
[[ -s Resources/transmission/licenses/COPYING ]] || fail "Transmission's licence is missing from the sources"
while IFS= read -r -d '' file; do
  cmp -s "$file" "$app/Contents/Resources/transmission-licenses/${file#Resources/transmission/licenses/}" ||
    fail "missing or different in the app: $file"
done < <(find Resources/transmission/licenses -type f ! -name .DS_Store -print0)
# The build script notes the patch it used. A patch that was changed later needs a new build.
patch=Resources/transmission/transmission-4.1.5-aroha.patch
grep -q "$(shasum -a 256 "$patch" | cut -d ' ' -f 1)" "$app/Contents/Resources/transmission-licenses/CHANGES-BY-AROHA.txt" ||
  fail "transmission-daemon was not built with $patch, run Tools/build-transmission-daemon.sh"

for model in {M5,ArtCNN}_{720,1080}.mlmodelc; do
  for file in coremldata.bin analytics/coremldata.bin metadata.json model.mil weights/weight.bin; do
    [[ -s "Resources/Neural/$model/$file" ]] || fail "source model is incomplete: $model/$file"
  done
done

checked=0
for folder in Neural shaders subtitle-fonts licenses; do
  while IFS= read -r -d '' file; do
    cmp -s "$file" "$app/Contents/$file" || fail "missing or different in the app: $file"
    checked=$((checked + 1))
  done < <(find "Resources/$folder" -type f ! -name .DS_Store -print0)
done
[[ -d "$app/Contents/Frameworks/Sparkle.framework" ]] || fail "Sparkle.framework is missing, the app could not update itself"
rtc="$app/Contents/Frameworks/LiveKitWebRTC.framework"
[[ -d "$rtc" && "$(lipo -archs "$rtc/LiveKitWebRTC")" == arm64 ]] || fail "LiveKitWebRTC.framework is missing or not thinned to arm64"
plutil -extract NSMicrophoneUsageDescription raw "$app/Contents/Info.plist" >/dev/null 2>&1 || fail "NSMicrophoneUsageDescription is missing, the app would stop when a room is made or joined"
echo "Bundle resources match the sources ($checked files)"
