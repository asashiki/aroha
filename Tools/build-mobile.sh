#!/usr/bin/env bash
# Builds Aroha for iPhone and iPad into Mobile/.dd/Build/Products/<Config>-iphoneos/Aroha.app, unsigned unless a team is given.
#   AROHA_MPV_PATH=<checkout of mpv-build with an iOS build> Tools/build-mobile.sh [Debug|Release] [team] [device id]
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-Debug}" team="${2:-}" destination="generic/platform=iOS"
if [[ -n "${3:-}" ]]; then destination="id=$3"; fi
xcodegen="$(./Tools/install_xcodegen.sh ~/.cache)"
cd Mobile
"$xcodegen" generate --quiet
signing=(CODE_SIGNING_ALLOWED=NO)
if [[ -n "$team" ]]; then
  signing=(DEVELOPMENT_TEAM="$team" -allowProvisioningUpdates -allowProvisioningDeviceRegistration)
fi
mkdir -p .dd
# The whole log is kept: the first error is often not among the last lines.
if ! xcodebuild -project ArohaMobile.xcodeproj -scheme ArohaMobile -configuration "$config" -destination "$destination" \
  -derivedDataPath .dd "${signing[@]}" build > .dd/build.log 2>&1; then
  grep -E $'error:|^\t|BUILD FAILED|^Undefined symbols|^  "_' .dd/build.log | sort -u
  exit 1
fi
echo "Mobile/.dd/Build/Products/$config-iphoneos/Aroha.app"
