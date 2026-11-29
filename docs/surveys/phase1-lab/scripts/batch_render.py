import os, subprocess, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from matrix import CONFIGS, FRAMES
from render import render, OUT
KEEP_FULL = {"ewa_lanczos", "chain_m5", "chain_m5_rl", "artcnn_c4f16_ds", "deband_m5", "deband_off"}
DEBAND_FRAMES = ["sky", "himmel", "walk"]
jobs = []
for cfg, (grp, *_ ) in CONFIGS.items():
    frames = DEBAND_FRAMES if grp == "deband" else [f for f in FRAMES if f != "sky"]
    if cfg == "ewa_lanczos": frames = list(FRAMES)
    jobs += [(cfg, f) for f in frames]
t0 = time.time()
for i, (cfg, f) in enumerate(jobs):
    crop = f"{OUT}/{f}/{cfg}.crop.png"
    if os.path.exists(crop): continue
    full = render(cfg, f)
    x, y, w, h = FRAMES[f][2]
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", full, "-vf", f"crop={w}:{h}:{x}:{y}", crop], check=True)
    if cfg not in KEEP_FULL: os.remove(full)
    print(f"[{i+1}/{len(jobs)}] {time.time()-t0:.0f}s {f}/{cfg}", flush=True)
print("DONE")
