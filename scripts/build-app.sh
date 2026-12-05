#!/bin/zsh
# Build Aroha.app with SwiftPM only (Command Line Tools, no Xcode) and ad-hoc sign it.
# usage: scripts/build-app.sh [debug|release]   → build/Aroha.app ; also links ~/.local/bin/aroha
set -euo pipefail
cd "$(dirname "$0")/.."
CONF=${1:-release}
nice -n 10 swift build -c "$CONF" --product ArohaApp
nice -n 10 swift build -c "$CONF" --product aroha
BIN=$(swift build -c "$CONF" --show-bin-path)
APP=build/Aroha.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN/ArohaApp" "$APP/Contents/MacOS/Aroha"
cp "$BIN/aroha" "$APP/Contents/Helpers/aroha"
# Our VapourSynth plugin for 2x interpolation (Apple VideoToolbox).
mkdir -p "$APP/Contents/PlugIns"
VSINC=$(dirname "$(find /opt/homebrew/opt/vapoursynth/ -name VapourSynth4.h 2>/dev/null | head -1)")
clang -fobjc-arc -O2 -dynamiclib -I"$VSINC" app/Plugins/vtinterp/vtinterp.m -o "$APP/Contents/PlugIns/aroha-vtinterp.dylib" \
  -framework Foundation -framework VideoToolbox -framework CoreMedia -framework CoreVideo
VERSION=$(git describe --tags --always 2>/dev/null || echo dev)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Aroha</string>
  <key>CFBundleDisplayName</key><string>Aroha</string>
  <key>CFBundleIdentifier</key><string>win.aroha.app</string>
  <key>CFBundleExecutable</key><string>Aroha</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.entertainment</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Video</string><key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSItemContentTypes</key><array><string>public.movie</string><string>org.matroska.mkv</string></array>
  </dict></array>
</dict></plist>
PLIST
codesign -f -s - --deep "$APP" >/dev/null
mkdir -p ~/.local/bin && ln -sf "$PWD/$APP/Contents/Helpers/aroha" ~/.local/bin/aroha
echo "built $APP ($CONF) · CLI linked at ~/.local/bin/aroha"
