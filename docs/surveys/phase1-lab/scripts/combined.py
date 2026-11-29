"""Shader chain in gpu-next window at 2x (48 fresh fps) + RIFE inference concurrently: does either starve?"""
import json, subprocess, sys, time, threading, os
from mpvctl import Mpv, SH
from matrix import CONFIGS, BASE
from bench import gpu_util
cfg, policy = sys.argv[1], sys.argv[2]
grp, label, extra, shaders = CONFIGS[cfg]
opts = BASE + extra + ["--glsl-shaders=" + ":".join(f"{SH}/{s}" for s in shaders), "--speed=2", "--video-sync=display-resample"]
m = Mpv("../footage/bocchi.mp4", opts, start=20, pause=False)
time.sleep(2.0); m.get("vo-passes")
d0 = (m.get("frame-drop-count") or 0, m.get("vo-delayed-frame-count") or 0)
rife = subprocess.Popen(["/opt/homebrew/bin/python3.15", "../rife/rife_bench.py", "../footage/bocchi.mp4", "50", "72", f"split-coarse-metal:{policy}"],
                        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
samples = []
while rife.poll() is None:
    u = gpu_util(); samples.append(u) if u is not None else None; time.sleep(0.25)
out = rife.stdout.read().strip().splitlines()[-1]
vp = m.get("vo-passes") or {"fresh": []}
d1 = (m.get("frame-drop-count") or 0, m.get("vo-delayed-frame-count") or 0)
m.close()
r = json.loads(out)
print(json.dumps({"cfg": cfg, "policy": policy, "gpu_util": round(sum(samples)/max(1,len(samples)),1),
                  "shader_ms": round(sum(p["avg"] for p in vp["fresh"])/1e6, 2), "drops": d1[0]-d0[0], "delayed": d1[1]-d0[1],
                  "rife_ms_mean": r.get("rife_ms_mean"), "rife_ms_p95": r.get("rife_ms_p95"), "synth": r.get("synth")}, ensure_ascii=False), flush=True)
