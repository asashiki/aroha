#!/bin/bash
# Run after Tools/build.sh Debug on a Mac. Opens one full-screen test window for ~10s.
set -euo pipefail
cd "$(dirname "$0")/.."
products="$PWD/.dd/Build/Products/Debug"
probeDir="$(mktemp -d "${TMPDIR:-/tmp}/aroha-fullscreen.XXXXXXXX")"
trap 'rm -rf "$probeDir"' EXIT
mkdir -p "$probeDir/QA.app/Contents/MacOS" build/fullscreen
cat > "$probeDir/QA.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>win.aroha.fullscreenqa</string>
<key>CFBundleName</key><string>Aroha UI Test</string>
<key>CFBundleExecutable</key><string>check</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
ffmpeg -v error -f lavfi -i color=c=0x334A62:size=960x540:rate=24 -t 20 \
    -c:v libx264 -threads 2 -preset ultrafast -g 48 "$probeDir/sample.mp4"
frameworks=()
for framework in "$products"/Lib*.framework "$products"/lcms2.framework; do
    name="$(basename "$framework" .framework)"
    frameworks+=(-framework "$name")
done
xcrun swiftc -parse-as-library -swift-version 6 -enable-testing -target arm64-apple-macos14.0 -I "$products" -F "$products" Tools/FullscreenRegression.swift "$products"/*.o "${frameworks[@]}" "$products/libMoltenVK.a" -Xlinker -rpath -Xlinker "$products" -framework CoreML -lz -lbz2 -liconv -lexpat -lresolv -lxml2 -lc++ -lsqlite3 -Xlinker -dead_strip -o "$probeDir/QA.app/Contents/MacOS/check"
open -n -W --env CFFIXED_USER_HOME="$probeDir" --stdout "$probeDir/last.log" --stderr "$probeDir/err.log" "$probeDir/QA.app"

cat "$probeDir/last.log"
for frame in before after home playing window windowPlayer windowReturn; do
    if [[ -f "$probeDir/$frame.png" ]]; then cp "$probeDir/$frame.png" build/fullscreen/; fi
done
for shot in "$probeDir"/Aroha*.png; do
  if [[ -f "$shot" ]]; then cp "$shot" build/fullscreen/screenshot.png; fi
done
if [[ ! -f "$probeDir/passed" ]]; then
  tail -10 "$probeDir/err.log"
  if [[ -f "$probeDir/Library/Logs/Aroha/aroha.log" ]]; then tail -10 "$probeDir/Library/Logs/Aroha/aroha.log"; fi
  exit 1
fi
echo "PASS. Check build/fullscreen/after.png for sidebar or titlebar overlap."
