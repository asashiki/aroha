#!/usr/bin/env python3
"""Leaves out of the bundled subtitle font what subtitles do not use: rare scripts and glyph names.

Every Chinese character stays. What is missing afterwards comes from the system's fonts.
  pip install fonttools
  Tools/trim-subtitle-font.py <original font> Resources/subtitle-fonts/go-noto-current-regular.ttf
"""
import sys

from fontTools import subset
from fontTools.ttLib import TTFont

KEPT = [
    (0x0020, 0x052F), (0x1E00, 0x1EFF),                                          # Latin, Greek, Cyrillic, Vietnamese
    (0x0600, 0x06FF), (0x0750, 0x077F), (0xFB50, 0xFDFF), (0xFE70, 0xFEFF),      # Arabic
    (0x0900, 0x097F), (0x0E00, 0x0E7F),                                          # Hindi, Thai
    (0x2000, 0x23FF), (0x2460, 0x27BF), (0x2900, 0x297F), (0x2B00, 0x2BFF),      # punctuation, signs, arrows, notes
    (0x2E80, 0x9FFF), (0xF900, 0xFAFF), (0xFE10, 0xFE1F), (0xFE30, 0xFE6F),      # Chinese, Japanese, single Hangul letters
    (0xFF00, 0xFFEF), (0x1B000, 0x1B16F), (0x20000, 0x3FFFF),
]

source, target = sys.argv[1:]
# Hinting stays: it is 0.1 MB, and without it Latin letters are drawn differently.
options = subset.Options(name_IDs=["*"], name_languages=["*"], hinting=True, glyph_names=False, notdef_outline=True)
characters = TTFont(source).getBestCmap()
font = subset.load_font(source, options)
cutter = subset.Subsetter(options)
cutter.populate(unicodes=[c for c in characters if any(a <= c <= b for a, b in KEPT)])
cutter.subset(font)
font.save(target)
