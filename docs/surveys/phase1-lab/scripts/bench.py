import sys, time, json, re, subprocess, threading
def gpu_util():
    o = subprocess.run(['ioreg','-r','-c','IOAccelerator','-d','1'],capture_output=True,text=True).stdout
    m = re.search(r'"Device Utilization %"=(\d+)', o)
    return int(m.group(1)) if m else None
from mpvctl import *
def run(src, opts, speed=1.0, secs=8.0, start=20):
    m = Mpv(src, [f"--speed={speed}", "--video-sync=display-resample"] + opts, start=start, pause=False)
    time.sleep(2.0)
    d0 = (m.get("frame-drop-count") or 0, m.get("vo-delayed-frame-count") or 0)
    samples, stop = [], threading.Event()
    def sampler():
        while not stop.is_set():
            u = gpu_util()
            if u is not None: samples.append(u)
            time.sleep(0.25)
    th = threading.Thread(target=sampler); th.start()
    time.sleep(secs)
    stop.set(); th.join()
    vp = m.get("vo-passes") or {"fresh": []}
    d1 = (m.get("frame-drop-count") or 0, m.get("vo-delayed-frame-count") or 0)
    m.close()
    passes = [(p["desc"], p["avg"]/1e6, p["peak"]/1e6) for p in vp["fresh"]]
    return {"gpu_util": round(sum(samples)/len(samples),1) if samples else None, "gpu_ms": round(sum(p[1] for p in passes),3), "drops": d1[0]-d0[0], "delayed": d1[1]-d0[1], "passes": passes}
if __name__ == "__main__":
    for sp in (1.0, 2.0):
        for name, o in [("none", [chain()]), ("m5", [chain("Anime4K/Anime4K_Clamp_Highlights.glsl","Anime4K/Anime4K_Restore_CNN_M.glsl","Anime4K/Anime4K_Upscale_CNN_x2_M.glsl")])]:
            r = run("../footage/bocchi.mp4", o, speed=sp)
            print(sp, name, r["gpu_ms"], "ms", "drops", r["drops"], "delayed", r["delayed"])
