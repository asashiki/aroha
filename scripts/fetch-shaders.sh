#!/bin/zsh
# Download the open-source GLSL shaders Aroha uses into ~/Library/Application Support/Aroha/shaders.
# Anime4K v4.0.1 (MIT, bloc97/Anime4K) · ArtCNN (MIT, Artoriuz/ArtCNN). Re-run any time; idempotent.
set -euo pipefail
DST="$HOME/Library/Application Support/Aroha/shaders"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$DST/Anime4K" "$DST/ArtCNN"
curl -fsSL -o "$TMP/a4k.zip" https://github.com/bloc97/Anime4K/releases/download/v4.0.1/Anime4K_v4.0.zip
unzip -q -o "$TMP/a4k.zip" -d "$TMP/a4k"
find "$TMP/a4k" -name 'Anime4K_*.glsl' -exec cp {} "$DST/Anime4K/" \;
for f in ArtCNN_C4F16.glsl ArtCNN_C4F32.glsl ArtCNN_C4F16_DS.glsl; do
  curl -fsSL -o "$DST/ArtCNN/$f" "https://raw.githubusercontent.com/Artoriuz/ArtCNN/main/GLSL/$f" || echo "skip $f"
done
echo "shaders → $DST ($(ls "$DST/Anime4K" | wc -l | tr -d ' ') Anime4K, $(ls "$DST/ArtCNN" | wc -l | tr -d ' ') ArtCNN)"
