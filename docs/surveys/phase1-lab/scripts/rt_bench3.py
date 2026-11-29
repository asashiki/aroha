"""One persistent fullscreen gpu-next mpv; switch configs live via IPC. Clock-independent load via macmon gpu_scaled_ratio.
usage: rt_bench3.py CLIP START CFG1,CFG2 MODES(off,ane,gpu) SECS TAG"""
import json, os, sys, time, threading, statistics as st
sys.path.insert(0, os.path.expanduser("~/Project/Aroha/aroha-lab/bench"))
from mpvctl import Mpv, SH
from matrix import CONFIGS, BASE
from rt_bench import Macmon, summarize
HERE = os.path.dirname(os.path.abspath(__file__))
os.environ["DYLD_LIBRARY_PATH"] = os.path.join(HERE, "lib")
OUT = os.path.expanduser("~/Project/Aroha/aroha-lab/rt3_results.json")
STATS = "/tmp/aroha_rife_rt.json"
os.environ["AROHA_RIFE_STATS"] = STATS

def kv(opt):
    k, _, v = opt[2:].partition("="); return k, v

def apply(m, cfg, mode):
    grp, label, extra, shaders = CONFIGS[cfg]
    m.cmd("vf", "clr", "")
    for o in BASE + extra:
        k, v = kv(o); m.cmd("set_property_string", k, v)
    m.cmd("set_property", "glsl-shaders", [f"{SH}/{s}" for s in shaders])
    m.cmd("set_property_string", "hwdec", "videotoolbox-copy" if mode != "off" else "videotoolbox")
    if mode != "off":
        if os.path.exists(STATS): os.remove(STATS)
        m.cmd("vf", "set", f"vapoursynth=file={HERE}/rife_rt_{mode}.vpy:buffered-frames=6:concurrent-frames=2")

def measure(m, mm, secs):
    for _ in range(6): m.get("vo-passes"); time.sleep(0.5)
    d0 = [m.get(p) or 0 for p in ("frame-drop-count", "vo-delayed-frame-count", "mistimed-frame-count")]
    polls, stop = [], threading.Event()
    def poll():
        while not stop.is_set():
            v = m.get("vo-passes") or {"fresh": []}
            polls.append(sum(p["avg"] for p in v["fresh"]) / 1e6 if v["fresh"] else 0.0); time.sleep(2)
    th = threading.Thread(target=poll); th.start()
    on = summarize(mm.window(secs)); stop.set(); th.join()
    d1 = [m.get(p) or 0 for p in ("frame-drop-count", "vo-delayed-frame-count", "mistimed-frame-count")]
    return on, [b - a for a, b in zip(d0, d1)], polls, m.get("estimated-vf-fps")

if __name__ == "__main__":
    clip, start, cfgs, modes, secs, tag = sys.argv[1], float(sys.argv[2]), sys.argv[3].split(","), sys.argv[4].split(","), float(sys.argv[5]), sys.argv[6]
    res = json.load(open(OUT)) if os.path.exists(OUT) else []
    mm = Macmon()
    bg0 = summarize(mm.window(10))
    m = Mpv(clip, ["--loop-file=inf", "--video-sync=display-resample"] + BASE, start=start, pause=False)
    time.sleep(5)
    rows = []
    for cfg in cfgs:
        for mode in modes:
            apply(m, cfg, mode)
            m.cmd("seek", start, "absolute"); time.sleep(4)
            on, d, polls, vfps = measure(m, mm, secs)
            rs = {}
            if mode != "off" and os.path.exists(STATS):
                dd = json.load(open(STATS)); ms = sorted(dd["ms"][8:])
                rs = {"synth_ratio": round(dd["synth"] / max(1, dd["frames"]), 3), "rife_ms": round(st.mean(ms), 1) if ms else None,
                      "rife_p95": ms[int(len(ms) * .95)] if ms else None}
            rows.append({"tag": tag, "clip": os.path.basename(clip), "cfg": cfg, "mode": mode, "on": on, "drops": d[0], "delayed": d[1], "mistimed": d[2],
                         "pass_ms": round(st.mean([p for p in polls if p > 0]), 2) if any(polls) else 0, "pass_alive": round(sum(1 for p in polls if p > 0) / max(1, len(polls)), 2),
                         "vf_fps": round(vfps, 2) if vfps else None, **rs})
            r = rows[-1]
            print(f'{tag:8s} {cfg:24s} {mode:4s} load={on.get("scaled")}% f={on.get("freq")}MHz gpu={on.get("gpu_w")}W ane={on.get("ane_w")}W all={on.get("all_w")}W '
                  f'T={on.get("gpu_temp")}C drop={d[0]} delay={d[1]} pass={r["pass_ms"]}ms alive={r["pass_alive"]} rife={r.get("rife_ms")}/{r.get("rife_p95")} synth={r.get("synth_ratio")}', flush=True)
    m.close(); time.sleep(5)
    bg1 = summarize(mm.window(10)); mm.close()
    bg = {k: round((bg0.get(k, 0) + bg1.get(k, 0)) / 2, 2) for k in bg0}
    for r in rows:
        r["bg"] = bg; r["net_load"] = round(r["on"]["scaled"] - bg["scaled"], 1)
        fps = (r["vf_fps"] or 23.976 * (2 if r["mode"] != "off" else 1))
        r["fullclock_ms_per_outframe"] = round(r["net_load"] / 100 * 1000 / fps, 2)
    res += rows; json.dump(res, open(OUT, "w"), ensure_ascii=False, indent=1)
    print(f"background(idle, no mpv): load={bg['scaled']}% gpu={bg['gpu_w']}W all={bg['all_w']}W")
