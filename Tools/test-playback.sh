#!/bin/bash
# Run after a local SwiftPM debug build. No account, network, real media, or window required.
set -euo pipefail
cd "$(dirname "$0")/.."
products="${AROHA_PRODUCTS:-.build/debug}"
work="$(mktemp -d "${TMPDIR:-/tmp}/aroha-player-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
frameworks=()
for framework in "$products"/*.framework; do
    name="$(basename "$framework" .framework)"
    frameworks+=(-framework "$name")
done
for name in Accelerate AVFoundation CoreImage CoreML CoreMedia CoreVideo Metal QuartzCore AppKit \
    CoreAudio AudioToolbox CoreFoundation CoreText Security VideoToolbox Foundation IOKit OpenGL IOSurface; do
    frameworks+=(-framework "$name")
done
xcrun swiftc -swift-version 6 -j 2 -whole-module-optimization -target arm64-apple-macos14.0 \
    -parse-as-library -module-name ArohaPlayer -I "$products" -F "$products" \
    Sources/ArohaPlayer/*.swift Sources/ArohaPlayer/Engine/*.swift Tools/PlaybackRegression.swift \
    "$products"/{ArohaCore,_MPVKit,_FFmpeg}.o "${frameworks[@]}" "$products/libMoltenVK.a" \
    -lz -lbz2 -liconv -lexpat -lresolv -lxml2 -lc++ -lsqlite3 -Xlinker -dead_strip -o "$work/check"
ffmpeg -hide_banner -loglevel error -f lavfi -i testsrc2=size=320x180:rate=24 \
    -f lavfi -i sine=frequency=1000:sample_rate=48000 -t 12 -c:v libx264 -threads 2 \
    -preset ultrafast -g 48 -c:a aac "$work/sample.mp4"
CFFIXED_USER_HOME="$work" "$work/check" "$work/sample.mp4"
