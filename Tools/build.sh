#!/usr/bin/env bash
# Builds Aroha.app (Debug by default) into .dd/Build/Products/<Config>/Aroha.app.
#   Tools/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-Debug}"
if [[ -n "${AROHA_MPV_PATH:-}" ]]; then
  echo "libmpv: local build from $AROHA_MPV_PATH"
fi
xcodegen="$(./Tools/install_xcodegen.sh ~/.cache)"
"$xcodegen" generate --quiet
# Lines starting with a tab name the steps that failed. Some tools, like the icon compiler, fail without an "error:" line.
xcodebuild -project Aroha.xcodeproj -scheme Aroha -configuration "$config" -destination platform=macOS,arch=arm64 \
  -derivedDataPath .dd CODE_SIGNING_ALLOWED=YES build 2>&1 | grep -E $'error:|warning: unre|^\t|BUILD (SUCCEEDED|FAILED)'
test -d ".dd/Build/Products/$config/Aroha.app" && echo ".dd/Build/Products/$config/Aroha.app"
