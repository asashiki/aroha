#!/bin/sh
# Aroha's libmpv: mpv-build at Plezy's pin plus the vtinterp filter (mpv/9001-aroha-vf-vtinterp.patch), macOS only.
# Clones mpv-build next to this repo (../aroha-mpv-build, which apple/project.yml's MPVKit path points at), adds the
# patch, builds libmpv over mpv-build's prebuilt dependencies and points the package's Libmpv target at the result.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dest=${1:-"$here/../../aroha-mpv-build"}
pin=101582ab6a0d162e57e8eac29dd00eadf42a18c3
if [ ! -d "$dest/.git" ]; then
    git clone https://github.com/edde746/mpv-build "$dest"
fi
cd "$dest"
git checkout -q "$pin"
cp "$here/mpv/9001-aroha-vf-vtinterp.patch" patches/mpv/pool/
grep -qx 9001-aroha-vf-vtinterp.patch patches/mpv/series.apple || echo 9001-aroha-vf-vtinterp.patch >> patches/mpv/series.apple
make build platform=macos libs=libmpv use-prebuilt
python3 - <<'PY'
import re
s = open("Package.swift").read()
s = re.sub(r'name: "Libmpv",\s*url: "[^"]*",\s*checksum: "[^"]*"',
           'name: "Libmpv",\n            path: "dist/release/xcframework/Libmpv.xcframework"', s)
open("Package.swift", "w").write(s)
PY
echo "libmpv with vtinterp: $dest/dist/release/xcframework/Libmpv.xcframework"
