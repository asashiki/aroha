#!/bin/bash
# Checks that the Release build in .dd links the pinned libmpv and ships the pinned engine files.
# Runs right after Tools/build.sh Release, on GitHub or here.
set -euo pipefail
cd "$(dirname "$0")/.."
engine_revision=a6a1ed51d6bd0bbf616f81953991fd4c8c6a0130
archive_sha=7d84a58e7e6072a1663c939b44d50d81f19018ea6f5f91eccfb9b82fd2d743bd
engine=.dd/aroha-anime-engine
packages=.dd/SourcePackages
archive="$packages/artifacts/mpv-build/Libmpv/Libmpv.xcframework/macos-arm64_x86_64/Libmpv.framework/Libmpv"
linked=.dd/Build/Products/Release/Libmpv.framework/Libmpv
map=.dd/Build/Intermediates.noindex/Aroha.build/Release/Aroha.build/Aroha-arm64.map
app=.dd/Build/Products/Release/Aroha.app

fail() { echo "Release engine check failed: $*" >&2; exit 1; }
if [[ "$(git -C "$engine" rev-parse HEAD 2>/dev/null)" != "$engine_revision" || ! -d "$engine/.git" ]]; then
    rm -rf "$engine"
    git init --quiet "$engine"
    git -C "$engine" fetch --quiet --depth 1 https://github.com/asashiki/aroha-anime-engine "$engine_revision"
    git -C "$engine" checkout --quiet FETCH_HEAD
fi
for patch in "$engine"/plugin/mpv-apple-engine/patches/900[12]-*.patch; do
    cmp -s "$patch" "$packages/checkouts/mpv-build/patches/mpv/pool/${patch##*/}" || fail "mpv patch differs: ${patch##*/}"
done
python3 "$engine/tools/check-integration.py" --player . --app "$app"

# The patches only describe the library. These lines prove which build is inside the app.
printf '%s  %s\n' "$archive_sha" "$archive" | shasum -a 256 -c - || fail "unverified Libmpv build"
cmp -s "$archive" "$linked" || fail "Xcode used a different Libmpv; rebuild the Release target"
for obj in video_out_vo_avfoundation.m.o video_filter_vf_vtinterp.m.o; do
    grep -Fq "/$linked($obj)" "$map" || fail "$obj missing from the Release link map"
done
echo "Verified build inputs for engine $engine_revision"
