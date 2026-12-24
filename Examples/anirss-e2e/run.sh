#!/bin/bash
# The whole feature, offline: Aroha's own code installs ani-rss, subscribes, downloads from source.mjs and plays.
# Exits 0 only if everything asked for passed. Everything it writes is below /tmp, and it deletes nothing.
# A heavy command may take about 10 minutes, so a run is made of parts. Each goes through the shared lock from outside:
#   run-locked.sh run.sh --new 1 2 3 4 5        new empty folder, builds; prints the folder
#   run-locked.sh run.sh --continue FOLDER 6 7  goes on in that run with the same program
#   run-locked.sh run.sh --continue FOLDER 8
#   run-locked.sh run.sh --continue FOLDER F    files of others, part of step 8
#   run-locked.sh run.sh --continue FOLDER R    the subscribe race of step 8
#   run-locked.sh run.sh --continue FOLDER 9 10 the part with 10 ends with the verdict over the whole run
#   run-locked.sh run.sh --again FOLDER 4 5 6   rebuilds and repeats steps on what a run left behind (also 8, F, R, 9, 10)
# No process is left between parts. FOLDER/results.txt collects what all parts found.
# The downloader is always the one in this checkout's Resources/transmission, the one that ships.
# Overridable inputs: CACHE (ani-rss.jar, jre.tar.gz), SCRATCH, ARTIFACTS (another build's binary artifacts to share),
# LIMIT_MB (what FOLDERS may hold together), FOLDERS.
# E2E_LAST=1: step 10 ends after the uninstall and leaves the programs gone. 75: no room, nothing was started.
set -uo pipefail

CACHE=${CACHE:-/tmp/aroha-anirss-run/cache}
SCRATCH=${SCRATCH:-/tmp/aroha-anirss-check/e2e}
ARTIFACTS=${ARTIFACTS:-/tmp/aroha-anirss-build/artifacts}
LIMIT_MB=${LIMIT_MB:-11800} # MiB, as du counts; the folders stay below 12.5 GB
FOLDERS=${FOLDERS:-/tmp/aroha-anirss-build /tmp/aroha-anirss-check /tmp/aroha-anirss-run}
HERE=$(cd "$(dirname "$0")" && pwd -P)
DAEMON_ARCHIVE=$(cd "$HERE/../.." && pwd -P)/Resources/transmission/transmission-daemon-4.1.5-macos-arm64.tar.gz
SERVICE="home/Library/Application Support/Aroha/services/ani-rss"

say() { printf '[run %4ds] %s\n' "$SECONDS" "$*"; }
die() { printf '[run] FAIL: %s\n' "$*" >&2; exit 1; }
usage() { die "usage: run.sh --new STEPS | --continue FOLDER STEPS | --again FOLDER STEPS (STEPS: 1..10, F, R)"; }

mode=${1:-}
case $mode in
  --new) shift; WORK=/tmp/aroha-anirss-run/e2e/full-$(date +%Y%m%d-%H%M%S) ;;
  --continue | --again) [ $# -ge 2 ] || usage; WORK=$2; shift 2 ;;
  *) usage ;;
esac
[ $# -gt 0 ] || usage
STEPS="$*"
for step in $STEPS; do
  case $step in [1-9] | 10 | F | R) ;; *) usage ;; esac
done
has() { local step; for step in "$@"; do case " $STEPS " in *" $step "*) return 0 ;; esac; done; return 1; }

port=0
case $mode in
  --new)
    has 1 && has 2 || die "a new run starts with steps 1 and 2"
    [ ! -e "$WORK" ] || die "$WORK is already there"
    need=450
    ;;
  *)
    ! has 1 2 || die "steps 1 and 2 belong to --new"
    [ -x "$WORK/$SERVICE/jre/Contents/Home/bin/java" ] && [ -s "$WORK/$SERVICE/config/application.yaml" ] &&
      [ -f "$WORK/results.txt" ] || die "no installation of a run in $WORK"
    # The subscriptions there point at the fixture's port, so it takes the same one.
    port=$(sed -n 's/.*mikan: { host: "http:\/\/127\.0\.0\.1:\([0-9]*\)".*/\1/p' "$WORK/$SERVICE/config/application.yaml")
    [ -n "$port" ] || die "no fixture port in the run's application.yaml"
    need=150
    ;;
esac

# Nothing is ever removed, so a part has to fit before it starts.
room() { # room FREE_GB NEEDED_MIB: says why not
  local free used
  free=$(($(df -k /tmp | awk 'NR == 2 { print $4 }') * 1024 / 1000000000))
  [ "$free" -ge "$1" ] || { echo "only $free GB are free on the disk, $1 are asked for"; return 1; }
  used=$(du -smc $FOLDERS 2>/dev/null | tail -n 1 | cut -f1)
  [ -n "$used" ] || { echo "the size of the test folders is unknown"; return 1; }
  [ $((used + $2)) -le "$LIMIT_MB" ] || { echo "the test folders hold $used MiB and $2 more are needed, the limit is $LIMIT_MB"; return 1; }
}
why=$(room 15 "$need") || { echo "[run] FAIL: $why; nothing was started" >&2; exit 75; }

mkdir -p "$WORK/home" "$WORK/helper"
WORK=$(cd "$WORK" && pwd -P)
# Every program of this check gets a home of its own below /tmp, so none can touch the user's data.
case $WORK in /private/tmp/*) ;; *) die "the folder must be below /tmp" ;; esac
export CFFIXED_USER_HOME="$WORK/home"
if [ "$mode" = --new ]; then
  : >"$WORK/results.txt"
  : >"$WORK/results.txt.start"
fi
# Where this part's lines begin.
from=$(($(cat "$WORK/results.txt" | wc -l) + 1))
echo "[run] folder $WORK, part: $STEPS" | tee -a "$WORK/results.txt"
tar -xzf "$DAEMON_ARCHIVE" -C "$WORK/helper" || die "cannot unpack $DAEMON_ARCHIVE"
echo "[run] downloader from the checkout, sha256 $(shasum -a 256 "$WORK/helper/bin/transmission-daemon" | cut -c1-16)" | tee -a "$WORK/results.txt"

BIN=$SCRATCH/debug/anirss-e2e
# --continue goes on with the program the run began with.
if [ "$mode" != --continue ]; then
  if [ -d "$ARTIFACTS" ] && [ ! -e "$SCRATCH/artifacts" ]; then
    mkdir -p "$SCRATCH"
    ln -s "$ARTIFACTS" "$SCRATCH/artifacts"
  fi
  swift build --package-path "$HERE" --scratch-path "$SCRATCH" --product anirss-e2e --disable-index-store \
    -debug-info-format none >"$WORK/build.log" 2>&1 ||
    { grep -E 'error:' "$WORK/build.log" | sort -u | head -40 >&2; die "build failed, see $WORK/build.log"; }
  say "built"
fi
[ -x "$BIN" ] || die "no program at $BIN"

# The user's own folders that Aroha would write to; only whether they exist.
real_home_marks() {
  local path
  for path in "$HOME/Movies/Aroha/自动追番" "$HOME/Library/Application Support/Aroha/services"; do
    [ -e "$path" ] && echo "$path"
  done
}
marks=$(real_home_marks)

# Anything with the work folder in its arguments, except the fixture (stopped separately).
left_processes() { ps -axww -o pid=,command= | awk -v dir="$WORK/home/" 'index($0, dir) && !/awk/'; }

FIXTURE_PID=
PHASE_PID=
GUARD_PID=
stopped=
fail() { echo "FAIL $*" | tee -a "$WORK/results.txt"; }
stop_guard() {
  [ -n "$GUARD_PID" ] || return 0
  pkill -P "$GUARD_PID" 2>/dev/null
  kill "$GUARD_PID" 2>/dev/null
  GUARD_PID=
}
cleanup() {
  local pid
  stop_guard
  # The program of an interrupted phase would go on starting things.
  [ -z "$PHASE_PID" ] || kill -9 "$PHASE_PID" 2>/dev/null
  for pid in $(left_processes | awk '{print $1}'); do kill -9 "$pid" 2>/dev/null; done
  if [ -n "$FIXTURE_PID" ]; then
    kill "$FIXTURE_PID" 2>/dev/null
    wait "$FIXTURE_PID" 2>/dev/null
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

: >"$WORK/fixture.json"
node "$HERE/source.mjs" --dir "$WORK/media" --mb 2 --port "$port" --cache "$CACHE" >"$WORK/fixture.json" 2>"$WORK/fixture.log" &
FIXTURE_PID=$!
until [ -s "$WORK/fixture.json" ]; do
  kill -0 "$FIXTURE_PID" 2>/dev/null || die "fixture died: $(<"$WORK/fixture.log")"
  sleep 0.2
done
FIXTURE_PORT=$(node -p 'JSON.parse(require("node:fs").readFileSync(process.argv[1])).port' "$WORK/fixture.json")
say "fixture $(<"$WORK/fixture.json")"
if [ "$mode" != --new ]; then
  # What was ever published is published again, so that the next episode is one ani-rss has never seen.
  last=$(ls "$WORK/media" | sed -n 's/^900001-lolihouse-0*\([0-9]*\)\..*/\1/p' | sort -n | tail -n 1)
  for ((n = 2; n < ${last:-2}; n++)); do
    curl -sf --noproxy '*' -X POST -o /dev/null "http://127.0.0.1:$FIXTURE_PORT/control/episode?subject=900001" || die "cannot publish"
  done
  say "published up to episode ${last:-2} again"
fi

# The ports Aroha wrote down.
recorded_ports() {
  node -e 'const f = require("node:fs"); try { const r = JSON.parse(f.readFileSync(process.argv[1])); console.log(r.port, r.controlPort, r.peerPort) } catch {}' \
    "$WORK/home/Library/Application Support/Aroha/services/ani-rss/aroha.json"
}

# Is a process of this run on the port? Other checks run at the same time and may have taken a port that ours gave up,
# so only a process with its arguments or open files in this work folder counts.
ours_on() {
  local pid
  for pid in $(lsof -nP -t -i"$1" 2>/dev/null); do
    { ps -ww -o command= -p "$pid"; lsof -nP -p "$pid" -Fn; } 2>/dev/null | grep -F "$WORK/" >/dev/null && return 0
  done
  return 1
}

# Nobody manages what runs after the app is gone, so all of it has to go by itself.
nothing_left() { # nothing_left STEP AFTER
  local end=$((SECONDS + 45)) port busy
  while [ -n "$(left_processes)" ] && [ $SECONDS -lt $end ]; do sleep 0.5; done
  busy=
  for port in $(recorded_ports); do [ "$port" != 0 ] || continue; ours_on ":$port" && busy="$busy $port"; done
  if [ -z "$(left_processes)" ] && [ -z "$busy" ]; then
    echo "ok   step $1: $2: no process and no port left" | tee -a "$WORK/results.txt"
  else
    fail "step $1: $2: ports:$busy processes: $(left_processes)"
  fi
}

phase() { # phase NAME EXPECTED_STATUS
  local status why started=$SECONDS
  [ -z "$stopped" ] || return 1
  why=$(room 10 0) || { fail "stopped before phase $1: $why"; stopped=1; return 1; }
  say "phase $1"
  : >"$WORK/timeout"
  env CFFIXED_USER_HOME="$WORK/home" E2E_HOME="$WORK/home" E2E_WORK="$WORK" E2E_FIXTURE="http://127.0.0.1:$FIXTURE_PORT" \
    E2E_HELPER="$WORK/helper/bin/transmission-daemon" E2E_STEPS="$STEPS" E2E_FOLDERS="$FOLDERS" E2E_LIMIT_MB="$LIMIT_MB" "$BIN" "$1" 2>"$WORK/$1.stderr" &
  PHASE_PID=$!
  # The mark tells this kill from the one a phase does to itself: both end with 137.
  # Only after the whole sleep: stop_guard ends the sleep first, and the rest must not run then.
  ( sleep 540 && { echo timeout >"$WORK/timeout"; kill -9 "$PHASE_PID"; } ) >/dev/null 2>&1 &
  GUARD_PID=$!
  wait "$PHASE_PID"
  status=$?
  PHASE_PID=
  stop_guard
  say "phase $1 ended with $status after $((SECONDS - started)) s"
  # 3: the program found no room, and quit.
  [ "$status" != 3 ] || stopped=1
  if [ -s "$WORK/timeout" ]; then
    fail "phase $1 did not end within 540 s"
    return 1
  fi
  if [ "$status" != "$2" ]; then
    fail "phase $1 ended with $status, expected $2: $(tail -n 5 "$WORK/$1.stderr")"
    return 1
  fi
}

# A phase that fails must not hide what the later ones would show. Only without an installation there is nothing to see.
run_phases() {
  if [ "$mode" = --new ]; then
    phase install 137
    nothing_left 1 "app killed during the install"
    [ -s "$WORK/$SERVICE/aroha.json" ] || { fail "stopped: the install left no record"; stopped=1; return; }
    phase use 0
    nothing_left 8 "app ended normally"
  elif has 3 4 5 6 7; then
    if [ "$mode" = --again ]; then phase again 0; else phase features 0; fi
    nothing_left 8 "app ended normally"
  fi
  # Before the kills: the last of those phases leaves a download for the next one to find.
  if has F; then
    phase others 0
    nothing_left 8 "app ended after the files of others"
  fi
  if has 8; then
    phase idle-kill 137
    nothing_left 8 "app killed idle"
    phase after-idle-kill 137
    nothing_left 8 "app killed mid-download"
  fi
  if has 8 9 10; then
    phase after-download-kill 0
    nothing_left 10 "at the end"
  fi
  if has R; then
    phase race 0
    nothing_left 8 "app ended after the race"
  fi
}
run_phases

kill "$FIXTURE_PID" 2>/dev/null
wait "$FIXTURE_PID" 2>/dev/null
ours_on "TCP:$FIXTURE_PORT" && fail "step 10: the fixture port is still open"
FIXTURE_PID=
[ "$(real_home_marks)" = "$marks" ] || fail "step 10: something appeared in the real home: $(real_home_marks)"
# A part that was cut short does not count as run.
[ -n "$stopped" ] || echo "done $STEPS" >>"$WORK/results.txt"

# Preferences don't follow the home folder: say which of this program's files the real home has from this run.
find "$HOME/Library/Preferences" "$HOME/Library/Caches" "$HOME/Library/HTTPStorages" "$HOME/Library/Logs" -maxdepth 1 \
  -name 'anirss-e2e*' -newer "$WORK/results.txt.start" 2>/dev/null | while read -r path; do
  say "note: written in the real home: $(ls -ld -T "$path" | awk '{print $5 " bytes, " $6 " " $7 " " $8}') $path"
done
say "disk: work $(du -sh "$WORK" | cut -f1), build $(du -sh "$SCRATCH" | cut -f1)"

ran() { grep -qE "^done (.* )?$1( |\$)" "$WORK/results.txt"; }
# An --again part answers for itself only: what an earlier try found is still in the file.
lines() { if [ "$mode" = --again ]; then tail -n +"$from" "$WORK/results.txt"; else cat "$WORK/results.txt"; fi; }
# verdict STEPS...: one line each, from what the lines say. Sets failed.
failed=0
verdict() {
  local step good bad word
  for step in "$@"; do
    good=$(lines | grep -c "^ok   step $step:")
    bad=$(lines | grep -c "^FAIL step $step:")
    if [ "$bad" != 0 ]; then word=FAIL; failed=1
    elif [ "$good" = 0 ]; then word="not run"; failed=1
    elif [ "$mode" != --again ] && ! ran "$step"; then word="not run to its end"; failed=1
    elif [ "$mode" != --again ] && [ "$step" = 8 ] && has 10 && ! ran R; then word="race not run"; failed=1
    elif [ "$mode" != --again ] && [ "$step" = 8 ] && has 10 && ! ran F; then word="files of others not run"; failed=1
    else word=pass; fi
    printf 'step %2d: %s (%d ok, %d failed)\n' "$step" "$word" "$good" "$bad"
  done
}

echo
if [ "$mode" != --again ] && has 10; then
  echo "== the whole run =="
  verdict 1 2 3 4 5 6 7 8 9 10
else
  echo "== this part =="
  numbers=
  for step in $STEPS; do step=${step/R/8}; numbers="$numbers ${step/F/8}"; done
  verdict $(echo $numbers | tr ' ' '\n' | sort -nu)
fi
# Also what no step number names, such as a phase that ended early.
! lines | grep '^FAIL' >/dev/null || failed=1
[ -z "$stopped" ] || failed=1
if [ "$failed" = 0 ]; then say "OK: $WORK"; else say "FAILED (details above and in $WORK)"; fi
exit "$failed"
