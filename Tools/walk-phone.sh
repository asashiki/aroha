#!/usr/bin/env bash
# Walks through the iPhone app in a new simulator, signed in to a stand-in server. Leaves a picture of every page and a film
# of the walk in <folder>.
#   export AROHA_MPV_PATH=<folder from Tools/simulator-engine.py>
#   Tools/walk-phone.sh packages <folder>
#   Tools/walk-phone.sh build <folder>
#   Tools/walk-phone.sh walk <folder> [device type]
set -euo pipefail
cd "$(dirname "$0")/.."
step="${1:?usage: $0 packages|build|walk <folder> [device type]}"
mkdir -p "${2:?usage: $0 $step <folder>}"
out="$(cd "$2" && pwd)"
data=Mobile/.dd-walk
project=(-project Mobile/ArohaMobile.xcodeproj -scheme ArohaMobile -derivedDataPath "$data")

case "$step" in
packages)
  xcodegen="$(./Tools/install_xcodegen.sh ~/.cache)"
  (cd Mobile && "$xcodegen" generate --quiet)
  # Xcode 26.5 can crash while the packages it has just fetched are added to the project. The next time they are there already.
  for _ in 1 2 3; do
    if xcodebuild "${project[@]}" -resolvePackageDependencies >> "$out/packages.log" 2>&1; then exit 0; fi
  done
  tail -40 "$out/packages.log"
  exit 1
  ;;
build)
  if ! xcodebuild build-for-testing "${project[@]}" -configuration Debug -destination "generic/platform=iOS Simulator" ARCHS=arm64 \
    CODE_SIGN_IDENTITY=- OTHER_SWIFT_FLAGS="\$(inherited) -Xcc -I$AROHA_MPV_PATH/simulator-headers" > "$out/build.log" 2>&1; then
    grep -E 'error:|^Undefined symbols|^  "_' "$out/build.log" | sort -u || tail -40 "$out/build.log"
    exit 1
  fi
  exit 0
  ;;
walk) ;;
*) echo "no step $step" >&2; exit 2 ;;
esac

work="$(mktemp -d)" server="" recorder="" phone=""
finish() {
  if [[ -n "$recorder" ]]; then kill -INT "$recorder" 2> /dev/null || true; wait "$recorder" 2> /dev/null || true; fi
  if [[ -n "$server" ]]; then kill "$server" 2> /dev/null || true; fi
  if [[ -n "$phone" ]]; then xcrun simctl delete "$phone" || true; fi
  rm -rf "$work"
}
trap finish EXIT

python3 Tools/standin-emby.py "$work/standin" 8096 > "$out/server.log" 2>&1 &
server=$!
phone="$(xcrun simctl create "Aroha walk" "${3:-iPhone SE (3rd generation)}")"
xcrun simctl bootstatus "$phone" -b > /dev/null
echo "the simulator is up after $SECONDS s"
curl -fs --retry 120 --retry-delay 1 --retry-connrefused -o /dev/null http://127.0.0.1:8096/System/Info/Public

# With job control, or the recorder would not hear the interrupt that ends its file.
set -m
xcrun simctl io "$phone" recordVideo --codec h264 --force "$out/walk.mp4" > /dev/null 2>&1 &
recorder=$!
set +m
status=0
xcodebuild test-without-building -xctestrun "$(ls "$data"/Build/Products/*.xctestrun)" -destination "id=$phone" \
  -resultBundlePath "$work/walk.xcresult" 2>&1 | tee "$out/walk.log" | grep -E --line-buffered 'error:|Test Case|TEST EXECUTE' || status=$?
if ! grep -q 'TEST EXECUTE SUCCEEDED' "$out/walk.log"; then status=1; fi
echo "the walk is over after $SECONDS s"

xcrun xcresulttool export attachments --path "$work/walk.xcresult" --output-path "$work/attachments"
python3 - "$work/attachments" "$out" << 'END'
import json, pathlib, re, shutil, sys
source, out = map(pathlib.Path, sys.argv[1:])
for test in json.loads((source / "manifest.json").read_text()):
    for file in test["attachments"]:
        name = file["suggestedHumanReadableName"]
        if name.endswith(".png"):
            # The name given in the walk, without the number and identifier added to it.
            shutil.copy(source / file["exportedFileName"], out / re.sub(r"_\d+_[0-9A-F-]{36}(?=\.png$)", "", name))
END
exit "$status"
