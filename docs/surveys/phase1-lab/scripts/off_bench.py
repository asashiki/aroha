"""Offscreen saturated bench (no window): mpv vf=gpu renders as fast as possible; macmon gpu_scaled_ratio (load at max clock)
x wall time / frames = full-clock GPU ms per frame. Background load sampled before each run and subtracted."""
import json, os, subprocess, sys, time, statistics as st
sys.path.insert(0, os.path.expanduser("~/Project/Aroha/aroha-lab/bench"))
sys.path.insert(0, os.path.expanduser("~/Project/Aroha/aroha-lab/rt"))
from mpvctl import SH
from matrix import CONFIGS, BASE
from rt_bench import Macmon, summarize
from gputime import proc_gpu_ns
FMAX = 1578.0  # M5 8-core GPU max MHz, derived from macmon freq*active/scaled
OUT = os.path.expanduser("~/Project/Aroha/aroha-lab/off_results.json")
W, H = 2940, 1654
def run(mm, clip, start, frames, cfg, w=W, h=H, reps=3):
    grp, label, extra, shaders = CONFIGS[cfg]
    out = []
    for rep in range(reps):
        bg = summarize(mm.window(1.5))
        args = ["mpv", clip, "--no-config", "--really-quiet", "--no-audio", "--hwdec=videotoolbox-copy", f"--start={start}", f"--frames={frames}",
                f"--vf=gpu=w={w}:h={h}", "--glsl-shaders=" + ":".join(f"{SH}/{s}" for s in shaders), "--o=/dev/null", "--of=nut", "--ovc=rawvideo"] + BASE + extra
        mm.buf, mm.on = [], True
        t0 = time.time(); p = subprocess.Popen(args); gns = 0
        while p.poll() is None:
            gns = max(gns, proc_gpu_ns(p.pid)); time.sleep(0.2)
        wall = time.time() - t0
        mm.on = False; on = summarize(mm.buf)
        ms_actual = gns / 1e6 / frames
        out.append({"wall": round(wall, 2), "fps": round(frames / wall, 1), "freq": on.get("freq"), "sys_load": on.get("scaled"), "bg": bg.get("scaled"),
                    "gpu_w": on.get("gpu_w"), "ms_actual": round(ms_actual, 2), "ms_fullclock": round(ms_actual * (on.get("freq") or FMAX) / FMAX, 2)})
    ms = [o["ms_fullclock"] for o in out]
    return {"clip": os.path.basename(clip), "cfg": cfg, "w": w, "h": h, "frames": frames, "ms_fullclock": round(st.median(ms), 2), "ms_actual": round(st.median(o["ms_actual"] for o in out), 2),
            "ms_spread": round(max(ms) - min(ms), 2), "runs": out}
if __name__ == "__main__":
    clip, start, frames, cfgs = sys.argv[1], float(sys.argv[2]), int(sys.argv[3]), sys.argv[4].split(",")
    w, h = (int(x) for x in (sys.argv[5] if len(sys.argv) > 5 else f"{W}x{H}").split("x"))
    res = json.load(open(OUT)) if os.path.exists(OUT) else []
    mm = Macmon(interval=250)
    try:
        for c in cfgs:
            r = run(mm, clip, start, frames, c, w, h); res.append(r); json.dump(res, open(OUT, "w"), ensure_ascii=False, indent=1)
            print(f'{r["clip"][:12]:12s} {w}x{h} {c:24s} {r["ms_fullclock"]:7.2f} ms ±{r["ms_spread"]}  ' + " | ".join(f'{o["ms_actual"]}ms@{o["freq"]}MHz' for o in r["runs"]), flush=True)
    finally: mm.close()
