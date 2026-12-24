#!/bin/bash
# Rebuild the transmission-daemon archive and licence texts in Resources/transmission/:
# the official source with transmission-4.1.5-aroha.patch.
#   Tools/build-transmission-daemon.sh [empty-work-dir]
# Needs only Xcode command line tools and network access.
# A rebuild changes the archive's sha256: update it in project.yml.
set -euo pipefail
out="$(cd "$(dirname "$0")/.." && pwd -P)/Resources/transmission"
patch="$out/transmission-4.1.5-aroha.patch"
work=${1:-$(mktemp -d)}
mkdir -p "$work" "$out"
work=$(cd "$work" && pwd -P)
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$work"

cm=cmake-3.31.8-macos-universal
src=transmission-4.1.5
curl -fsSLO "https://github.com/Kitware/CMake/releases/download/v3.31.8/$cm.tar.gz"
curl -fsSLO "https://github.com/transmission/transmission/releases/download/4.1.5/$src.tar.xz"
curl -fsSL -o fast-deep-equal.LICENSE https://unpkg.com/fast-deep-equal@3.1.3/LICENSE
shasum -a 256 -c - <<EOF
d1449f969c54d5c00886d5b643340d493dfb3c81cb39ee29b35453395c11ebf7  $cm.tar.gz
187b86e72850fad36d0cc29ec8a7e7983668c497c674c09247be881efe386105  $src.tar.xz
7bf9b2de73a6b356761c948d0e9eeb4be6c1270bd04c79cd489c1e400ffdfc1a  fast-deep-equal.LICENSE
EOF
tar xJf "$src.tar.xz"
# Our changes, explained at the top of the patch. No fuzz: a patch that only almost fits is wrong.
if ! patch -p1 -F0 -f -s --dry-run -d "$src" < "$patch"; then
    echo "error: $patch does not apply to $src, nothing was built" >&2
    exit 1
fi
patch -p1 -F0 -f -s -d "$src" < "$patch"
tar xzf "$cm.tar.gz"
cmake="$work/$cm/CMake.app/Contents/bin/cmake"

# -ffile-prefix-map keeps the builder's paths out of __FILE__ strings. CMake may
# spell a /private/tmp work dir as /tmp, so map both.
map="-ffile-prefix-map=$work/$src=$src -ffile-prefix-map=${work#/private}/$src=$src"
# A newer SDK offers APIs the deployment target lacks. libevent's probe reports
# pipe2 (macOS 27) as present and calls it unguarded, so preset that probe to "no"
# (transmission forwards the toolchain file to bundled subprojects). The -Werror
# flag fails the build on any other too-new API.
echo 'set(EVENT__HAVE_PIPE2 "" CACHE INTERNAL "pipe2 needs macOS 27")' > toolchain.cmake
flags="$map -Werror=unguarded-availability"
nice -n 10 "$cmake" -S "$src" -B build -G "Unix Makefiles" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE="$work/toolchain.cmake" \
    -DCMAKE_C_FLAGS="$flags" -DCMAKE_CXX_FLAGS="$flags" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 \
    -DCMAKE_IGNORE_PREFIX_PATH='/opt/homebrew;/usr/local' \
    -DENABLE_DAEMON=ON -DENABLE_GTK=OFF -DENABLE_QT=OFF -DENABLE_MAC=OFF \
    -DENABLE_CLI=OFF -DENABLE_TESTS=OFF -DENABLE_UTILS=OFF -DENABLE_NLS=OFF \
    -DINSTALL_DOC=OFF -DREBUILD_WEB=OFF -DWITH_CRYPTO=ccrypto -DWITH_SYSTEMD=OFF \
    -DUSE_SYSTEM_EVENT2=OFF -DUSE_SYSTEM_DEFLATE=OFF -DUSE_SYSTEM_DHT=OFF \
    -DUSE_SYSTEM_MINIUPNPC=OFF -DUSE_SYSTEM_NATPMP=OFF -DUSE_SYSTEM_UTP=OFF \
    -DUSE_SYSTEM_B64=OFF -DUSE_SYSTEM_PSL=OFF
nice -n 10 "$cmake" --build build --target transmission-daemon -j 3
# A weak import is an API newer than the deployment target: NULL on older macOS.
if nm -m build/daemon/transmission-daemon | awk '/\(undefined\) weak external/ { print; n++ } END { exit !n }'; then
    echo "error: weak imports would break on older macOS" >&2
    exit 1
fi

pkg=$(mktemp -d "$work/pkg.XXXXXX")
mkdir -p "$pkg/bin" "$pkg/licenses/third-party"
cp build/daemon/transmission-daemon "$pkg/bin/"
strip "$pkg/bin/transmission-daemon"
codesign --force -s - -o runtime "$pkg/bin/transmission-daemon"
cp -R "$src/web/public_html" "$pkg/web"
cp "$src/COPYING" "$src/AUTHORS" "$pkg/licenses/"
cp "$src"/licenses/*.txt "$pkg/licenses/"
# The GPL asks for a notice of what was changed and when: the text at the top of the patch.
{
    sed '/^diff --git /,$d' "$patch"
    echo "The complete source is the official transmission-4.1.5.tar.xz, the patch and the build
script. All three come with every release: https://github.com/asashiki/aroha/releases
Patch and script are also in the repository, as Resources/transmission/${patch##*/}
and Tools/build-transmission-daemon.sh.
sha256 of the patch: $(shasum -a 256 "$patch" | cut -d ' ' -f 1)"
} > "$pkg/licenses/CHANGES-BY-AROHA.txt"
tp="$pkg/licenses/third-party"
for f in dht/LICENCE fast_float/LICENSE-MIT fmt/LICENSE libb64/LICENSE.md \
    libdeflate/COPYING libevent/LICENSE libnatpmp/LICENSE libpsl/COPYING \
    libpsl/list/LICENSE libpsl/src/LICENSE.chromium libutp/LICENSE \
    madler-crcany/LICENSE miniupnp/LICENSE rapidjson/license.txt small/LICENSE \
    utfcpp/LICENSE wide-integer/LICENSE_1_0.txt; do
    cp "$src/third-party/$f" "$tp/$(echo "$f" | tr / -)"
done
# wildmat has no license file; its terms are the header of the source file.
cp "$src/third-party/wildmat/wildmat.c" "$tp/wildmat-wildmat.c"
cp fast-deep-equal.LICENSE "$tp/web-fast-deep-equal-LICENSE"

archive="$out/transmission-daemon-4.1.5-macos-arm64.tar.gz"
COPYFILE_DISABLE=1 tar czf "$archive" -C "$pkg" bin web licenses
mv "$out/licenses" "$(mktemp -d "$work/old.XXXXXX")/"
cp -R "$pkg/licenses" "$out/licenses"
shasum -a 256 "$archive"
