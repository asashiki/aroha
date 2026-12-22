#!/bin/bash
# Checks for the official Mac release. Building the player alone doesn't require the engine checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:?Provide the built or mounted Aroha.app}
engine=../aroha-anime-engine
mpv=../aroha-mpv-build
engine_revision=a6a1ed51d6bd0bbf616f81953991fd4c8c6a0130
archive_sha=7d84a58e7e6072a1663c939b44d50d81f19018ea6f5f91eccfb9b82fd2d743bd
archive="$mpv/dist/release/xcframework/Libmpv.xcframework/macos-arm64_x86_64/Libmpv.framework/Libmpv"
linked=.dd/Build/Products/Release/Libmpv.framework/Libmpv
map=.dd/Build/Intermediates.noindex/Aroha.build/Release/Aroha.build/Aroha-arm64.map

fail() { echo "Release engine check failed: $*" >&2; exit 1; }
git -C "$engine" diff --quiet "$engine_revision" -- plugin/mpv-apple-engine \
    plugin/aroha-video-plugin/PreInterp{Worker,Regression}.swift models/prebuilt tools/check-integration.py \
    || fail "engine sources differ from $engine_revision"
for patch in "$engine"/plugin/mpv-apple-engine/patches/900[12]-*.patch; do
    cmp -s "$patch" "$mpv/patches/mpv/pool/${patch##*/}" || fail "mpv patch differs: ${patch##*/}"
done
python3 "$engine/tools/check-integration.py" --player . --app "$app" \
    --mpv-source "$mpv/dist/libmpv-v0.41.0"

# A changed patch doesn't invalidate a previously built XCFramework or Xcode's cached copy.
printf '%s  %s\n' "$archive_sha" "$archive" | shasum -a 256 -c - || fail "unverified Libmpv build"
cmp -s "$archive" "$linked" || fail "Xcode used a different Libmpv; rebuild the Release target"
for obj in video_out_vo_avfoundation.m.o video_filter_vf_vtinterp.m.o; do
    grep -Fq "/$linked($obj)" "$map" || fail "$obj missing from the Release link map"
done
cmp -s "$app/Contents/MacOS/Aroha" .dd/Build/Products/Release/Aroha.app/Contents/MacOS/Aroha \
    || fail "published executable differs from the verified build"
echo "Verified build inputs for engine $engine_revision"
