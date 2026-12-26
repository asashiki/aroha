#!/bin/bash
# Play two generated clips in a build, hidden and silent, and check upscaling, interpolation, drops and sync.
#   Tools/check-playback.sh build/v2.2.0-13     the installer Tools/package-release.sh staged
#   Tools/check-playback.sh Aroha.app           any other build
# Needs ffmpeg and a real Apple silicon Mac: the machines of GitHub have no Neural Engine. Best while it is idle.
set -euo pipefail
cd "$(dirname "$0")/.."
target=${1:?usage: $0 <build/v... | Aroha.app>}
tmp=$(mktemp -d /tmp/aroha-playback.XXXXXX)
trap 'hdiutil detach -quiet "$tmp/volume" 2>/dev/null || true; rm -rf "$tmp"' EXIT

app=$target
if [[ ! -d "$target/Contents" ]]; then
  mkdir "$tmp/volume"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$tmp/volume" "$target"/Aroha-*-macOS-arm64.dmg
  app="$tmp/volume/Aroha.app"
fi
clip() {
  ffmpeg -v error -f lavfi -i "testsrc2=size=$1:rate=24000/1001" -f lavfi -i sine=frequency=440:sample_rate=48000 \
    -t 40 -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a aac "$2"
}
clip 1280x720 "$tmp/720.mkv"
clip 1920x1080 "$tmp/1080.mkv"
python3 -B Tools/check-release-playback.py "$app" "$tmp/720.mkv" --expect-backend ane-m5 --require-audio
python3 -B Tools/check-release-playback.py "$app" "$tmp/1080.mkv" --tier artcnn --expect-backend ane-artcnn --require-audio
echo "Playback checks passed"
