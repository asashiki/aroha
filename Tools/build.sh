#!/usr/bin/env bash
# Builds Aroha.app (Debug by default) into .dd/Build/Products/<Config>/Aroha.app.
#   Tools/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-Debug}"
xcodegen="$(../aroha/tools/install_xcodegen.sh ~/.cache)"
"$xcodegen" generate --quiet
xcodebuild -project Aroha.xcodeproj -scheme Aroha -configuration "$config" -destination platform=macOS,arch=arm64 \
  -derivedDataPath .dd CODE_SIGNING_ALLOWED=YES build 2>&1 | grep -E "error:|warning: unre|BUILD (SUCCEEDED|FAILED)" || true
test -d ".dd/Build/Products/$config/Aroha.app" && echo ".dd/Build/Products/$config/Aroha.app"
