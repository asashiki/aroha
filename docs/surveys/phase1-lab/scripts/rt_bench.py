"""End-to-end real-time bench: gpu-next/macvk fullscreen + shader chain (+ real RIFE via vf=vapoursynth),
with macmon sampling (clock-independent GPU load = gpu_scaled_ratio, power, temps) minus a background baseline."""
import json, os, subprocess, sys, threading, time, statistics as st
sys.path.insert(0, os.path.expanduser("~/Project/Aroha/aroha-lab/bench"))
from mpvctl import Mpv, SH
from matrix import CONFIGS, BASE
HERE = os.path.dirname(os.path.abspath(__file__))
os.environ["DYLD_LIBRARY_PATH"] = os.path.join(HERE, "lib")
OUT = os.path.expanduser("~/Project/Aroha/aroha-lab/rt_results.json")

class Macmon:
    def __init__(self, interval=500):
        self.p = subprocess.Popen(["macmon", "pipe", "-i", str(interval)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.buf, self.on = [], False
        threading.Thread(target=self._read, daemon=True).start()
    def _read(self):
        for line in self.p.stdout:
            if self.on:
                try: self.buf.append(json.loads(line))
                except Exception: pass
    def window(self, secs):
        self.buf, self.on = [], True; time.sleep(secs); self.on = False
        return self.buf
    def close(self): self.p.kill()

def summarize(samples):
    if not samples: return {}
    g = lambda k: st.mean(s.get(k) or 0 for s in samples)
    return {"scaled": round(g("gpu_scaled_ratio") * 100, 1), "active": round(g("gpu_active_ratio") * 100, 1),
            "freq": round(g("gpu_freq_mhz")), "gpu_w": round(g("gpu_power"), 2), "ane_w": round(g("ane_power"), 2),
            "cpu_w": round(g("cpu_power"), 2), "all_w": round(g("all_power"), 2),
            "gpu_temp": round(st.mean(s["temp"]["gpu_temp_avg"] for s in samples), 1),
            "cpu_temp": round(st.mean(s["temp"]["cpu_temp_avg"] for s in samples), 1), "n": len(samples)}

def run(mm, clip, cfg, rife=False, secs=30, start=0, speed=1.0, policy="cpu-ane", tag=""):
    grp, label, extra, shaders = CONFIGS[cfg]
    bg = summarize(mm.window(4))
    opts = BASE + extra + ["--glsl-shaders=" + ":".join(f"{SH}/{s}" for s in shaders), "--video-sync=display-resample", f"--speed={speed}"]
    stats_path = f"/tmp/aroha_rife_rt_{os.getpid()}.json"
    if rife:
        os.environ["AROHA_RIFE_POLICY"] = policy; os.environ["AROHA_RIFE_STATS"] = stats_path
        if os.path.exists(stats_path): os.remove(stats_path)
        opts += ["--hwdec=videotoolbox-copy", f"--vf=vapoursynth=file={HERE}/rife_rt.vpy:buffered-frames=6:concurrent-frames=2"]
    m = Mpv(clip, opts, start=start, pause=False)
    for _ in range(8): m.get("vo-passes"); time.sleep(0.5)
    d0 = (m.get("frame-drop-count") or 0, m.get("vo-delayed-frame-count") or 0, m.get("mistimed-frame-count") or 0)
    pass_polls = []
    stop = threading.Event()
    def poll():
        while not stop.is_set():
            v = m.get("vo-passes") or {"fresh": []}
            pass_polls.append(sum(p["avg"] for p in v["fresh"]) / 1e6 if v["fresh"] else 0.0)
            time.sleep(2.0)
    th = threading.Thread(target=poll); th.start()
    on = summarize(mm.window(secs))
    stop.set(); th.join()
    vp = m.get("vo-passes") or {"fresh": []}
    d1 = (m.get("frame-drop-count") or 0, m.get("vo-delayed-frame-count") or 0, m.get("mistimed-frame-count") or 0)
    vfps = m.get("estimated-vf-fps"); src = m.get("container-fps") or 23.976
    m.close()
    time.sleep(1.5)
    bg2 = summarize(mm.window(4))
    bg = {k: round((bg.get(k, 0) + bg2.get(k, 0)) / 2, 2) for k in bg} if bg and bg2 else (bg or bg2)
    rs = {}
    if rife and os.path.exists(stats_path):
        d = json.load(open(stats_path)); ms = sorted(d["ms"][8:])
        rs = {"synth_ratio": round(d["synth"] / max(1, d["frames"]), 3), "rife_ms": round(st.mean(ms), 1) if ms else None,
              "rife_p95": ms[int(len(ms) * .95)] if ms else None, "reasons": d["reasons"]}
    net = round(on.get("scaled", 0) - bg.get("scaled", 0), 1)
    out_fps = (vfps or src * speed * (2 if rife else 1))
    r = {"clip": os.path.basename(clip), "cfg": cfg, "rife": rife, "policy": policy if rife else None, "speed": speed,
         "bg": bg, "on": on, "net_load": net, "gpu_ms_fullclock_per_outframe": round(net / 100 * 1000 / out_fps, 2) if out_fps else None,
         "out_fps": round(out_fps, 2) if out_fps else None, "drops": d1[0] - d0[0], "delayed": d1[1] - d0[1], "mistimed": d1[2] - d0[2],
         "pass_ms": round(sum(p["avg"] for p in vp["fresh"]) / 1e6, 2), "pass_alive": round(sum(1 for x in pass_polls if x > 0) / max(1, len(pass_polls)), 2), **rs}
    return r

if __name__ == "__main__":
    clip = sys.argv[1]; cfgs = sys.argv[2].split(","); modes = sys.argv[3].split(",")  # e.g. off,ane
    secs = float(sys.argv[4]) if len(sys.argv) > 4 else 30; start = float(sys.argv[5]) if len(sys.argv) > 5 else 0
    res = json.load(open(OUT)) if os.path.exists(OUT) else []
    mm = Macmon()
    try:
        for cfg in cfgs:
            for mode in modes:
                r = run(mm, clip, cfg, rife=(mode != "off"), policy=("cpu-gpu" if mode == "gpu" else "cpu-ane"), secs=secs, start=start)
                res.append(r); json.dump(res, open(OUT, "w"), ensure_ascii=False, indent=1)
                print(f'{r["clip"][:14]:14s} {cfg:24s} {mode:4s} net={r["net_load"]:5.1f}% (bg {r["bg"].get("scaled")}%) '
                      f'{r["gpu_ms_fullclock_per_outframe"]}ms/f@{r["out_fps"]} gpu={r["on"].get("gpu_w")}W ane={r["on"].get("ane_w")}W '
                      f'pass={r["pass_ms"]}ms alive={r["pass_alive"]} T={r["on"].get("gpu_temp")}C drop={r["drops"]} delay={r["delayed"]} rife={r.get("rife_ms")}/{r.get("synth_ratio")}', flush=True)
                time.sleep(2)
    finally:
        mm.close()
