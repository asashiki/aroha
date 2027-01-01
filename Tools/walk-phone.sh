#!/usr/bin/env bash
# Walks through the iPhone app in a new simulator, signed in to a stand-in server. Leaves a picture of every page and a film
# of the walk in <folder>. "player" only signs in and walks through the player. "quits" only plays and quits again and again,
# and says how long each quit took.
#   export AROHA_MPV_PATH=<folder from Tools/simulator-engine.py>
#   Tools/walk-phone.sh packages <folder>
#   Tools/walk-phone.sh build <folder>
#   Tools/walk-phone.sh walk <folder> [pages|player|quits] [device type]
set -euo pipefail
cd "$(dirname "$0")/.."
step="${1:?usage: $0 packages|build|walk <folder> [pages|player|quits] [device type]}"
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
walk)
  case "${3:-pages}" in
  pages) tests=(-skip-testing:ArohaMobileWalk/Walk/testQuitting -skip-testing:ArohaMobileWalk/Walk/testPlayerAlone) ;;
  player) tests=(-only-testing:ArohaMobileWalk/Walk/testPlayerAlone) ;;
  quits) tests=(-only-testing:ArohaMobileWalk/Walk/testQuitting) ;;
  *) echo "no part $3" >&2; exit 2 ;;
  esac
  ;;
*) echo "no step $step" >&2; exit 2 ;;
esac

work="$(mktemp -d)" server="" recorder="" listener="" phone=""
finish() {
  if [[ -n "$recorder" ]]; then kill -INT "$recorder" 2> /dev/null || true; wait "$recorder" 2> /dev/null || true; fi
  if [[ -n "$listener" ]]; then kill "$listener" 2> /dev/null || true; fi
  if [[ -n "$server" ]]; then kill "$server" 2> /dev/null || true; fi
  if [[ -n "$phone" ]]; then xcrun simctl delete "$phone" || true; fi
  rm -rf "$work"
}
trap finish EXIT

python3 Tools/standin-emby.py "$work/standin" 8096 > "$out/server.log" 2>&1 &
server=$!
phone="$(xcrun simctl create "Aroha walk" "${4:-iPhone SE (3rd generation)}")"
xcrun simctl bootstatus "$phone" -b > /dev/null
echo "the simulator is up after $SECONDS s"
curl -fs --retry 120 --retry-delay 1 --retry-connrefused -o /dev/null http://127.0.0.1:8096/System/Info/Public

# With job control, or the recorder would not hear the interrupt that ends its file.
set -m
xcrun simctl io "$phone" recordVideo --codec h264 --force "$out/walk.mp4" > /dev/null 2>&1 &
recorder=$!
set +m
# The app's own log. The system doesn't keep these lines, so they can't be fetched afterwards.
xcrun simctl spawn "$phone" log stream --level debug --style compact --predicate 'subsystem == "win.aroha.player"' > "$out/app.log" 2>&1 &
listener=$!
: > "$out/walk.log"
TEST_RUNNER_PICTURES="$out" xcodebuild test-without-building -xctestrun "$(ls "$data"/Build/Products/*.xctestrun)" \
  -destination "id=$phone" "${tests[@]}" -resultBundlePath "$work/walk.xcresult" > "$out/walk.log" 2>&1 &
walk=$!
# What the app is doing when it doesn't quit within 10 s of being told to. The walk goes on.
quitting=0
look_at_quitting() {
  local last app
  last="$(grep -E '^ +t = ' "$out/walk.log" | tail -1 || true)"
  if [[ "$last" != *"Terminate win.aroha"* ]]; then quitting=0; return; fi
  quitting=$((quitting + 1))
  [[ "$quitting" == 5 ]] || return 0
  app="${last##*:}"
  { date; ps -o pid,ppid,stat,%cpu,time,command -p "$app" || echo "process $app is gone"; } >> "$out/quitting.txt" 2>&1
  sample "$app" 3 -mayDie -file "$out/quitting-$app.txt" > /dev/null 2>&1 || true
}
# An app that never comes to rest makes the walk wait 100 s for everything it looks for. What the app is doing says more.
while kill -0 "$walk" 2> /dev/null; do
  if grep -qE 'idle notification not received|Timed out while evaluating' "$out/walk.log"; then
    app="$(pgrep -nf '/Aroha\.app/Aroha' || true)"
    if [[ -n "$app" ]]; then
      ps -o pid,%cpu,rss,time -p "$app"
      sample "$app" 5 -mayDie -file "$out/stuck.txt" > /dev/null 2>&1 || true
    fi
    echo "the app is stuck, see stuck.txt"
    kill "$walk" 2> /dev/null || true
    break
  fi
  look_at_quitting
  sleep 2
done
status=0
wait "$walk" || status=1
grep -E 'error:|Test Case|TEST EXECUTE|^QUIT ' "$out/walk.log" || true
echo "the walk is over after $SECONDS s"
exit "$status"
