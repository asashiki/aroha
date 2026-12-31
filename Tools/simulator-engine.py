#!/usr/bin/env python3
"""Checks out the libmpv package Aroha uses, with the binaries of the project it comes from: Aroha's own are for the Mac
only, those also run in the iPhone simulator. They lack Aroha's patches, so this is for looking at pages, not for a release.

  python3 Tools/simulator-engine.py <new folder>      then set AROHA_MPV_PATH to that folder
"""
import json
from pathlib import Path
import re
import subprocess as sp
import sys

folder = Path(sys.argv[1]).resolve()
package = (Path(__file__).resolve().parent.parent / "Package.swift").read_text()
address, revision = re.search(r'url: "(https://github\.com/asashiki/mpv-build)", revision: "(\w+)"', package).groups()

folder.mkdir(parents=True)
for command in (["init", "-q"], ["fetch", "-q", "--depth", "1", address, revision], ["checkout", "-q", "FETCH_HEAD"]):
    sp.run(["git", "-C", folder, *command], check=True)

manifest = folder / "Package.swift"
text = manifest.read_text()
for library in json.loads((folder / "artifacts.json").read_text())["platforms"]["apple"]["libraries"].values():
    for name, file in library["frameworks"].items():
        text, count = re.subn(rf'(name: "{name}",\n(?:\s*//.*\n)*\s*url: ")[^"]*(",\n\s*checksum: ")[^"]*',
                              lambda m: f'{m[1]}{file["assetBase"]}/{file["asset"]}{m[2]}{file["checksum"]}', text)
        if count != 1:
            sys.exit(f"{name} is not in {manifest} once but {count} times")
manifest.write_text(text)

# FFmpeg's headers for AMD's encoder include these, and the module of Libavutil contains every header. Nothing uses them.
headers = folder / "simulator-headers/AMF/core"
headers.mkdir(parents=True)
(headers / "Factory.h").write_text("""#pragma once
typedef struct AMFFactory AMFFactory;
typedef struct AMFContext AMFContext;
typedef struct AMFTrace AMFTrace;
typedef struct AMFDebug AMFDebug;
typedef enum AMF_MEMORY_TYPE { AMF_MEMORY_UNKNOWN = 0 } AMF_MEMORY_TYPE;
typedef enum AMF_SURFACE_FORMAT { AMF_SURFACE_UNKNOWN = 0 } AMF_SURFACE_FORMAT;
""")
for name in ("Context.h", "Trace.h", "Debug.h"):
    (headers / name).write_text('#include "Factory.h"\n')
print(folder)
