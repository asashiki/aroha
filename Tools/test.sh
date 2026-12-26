#!/bin/bash
# Runs the unit tests in an empty home folder and fails when they leave a file of Aroha's in it: a plain `swift test`
# would have written that into the data of whoever runs it. Arguments go to `swift test`.
set -euo pipefail
cd "$(dirname "$0")/.."
testHome="$(mktemp -d /tmp/aroha-test-home.XXXXXX)"
trap 'rm -rf "$testHome"' EXIT

status=0
CFFIXED_USER_HOME="$testHome" swift test "$@" || status=$?

# SwiftPM keeps its own caches there, and the address of our libmpv in them has Aroha's name too.
left="$(find "$testHome" -type f -ipath "$testHome/*aroha*" ! -path "$testHome/Library/Caches/org.swift.swiftpm/*" | sed "s|^$testHome|~|")"
if [[ -n "$left" ]]; then
  echo "error: the tests wrote into the home folder:" >&2
  echo "$left" >&2
  exit 1
fi
exit "$status"
