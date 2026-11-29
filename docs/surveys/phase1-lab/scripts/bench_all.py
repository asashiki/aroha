import json, os, sys, time
from mpvctl import Mpv, SH
from matrix import CONFIGS, BASE
from bench import run
OUT = os.path.expanduser("~/Project/Aroha/aroha-lab/bench_results.json")
res = json.load(open(OUT)) if os.path.exists(OUT) else {}
SPEED2 = {"ewa_lanczos","chain_m5","chain_m5_rl","chain_m5_softl","chain_artcnn","chain_tigerest_default","chain_aggressive","artcnn_c4f16","artcnn_c4f32","a4k_rs_ul","deband_m5"}
plan = [(c,1.0) for c in CONFIGS] + [(c,2.0) for c in CONFIGS if c in SPEED2]
for cfg, sp in plan:
    key = f"{cfg}@{sp}"
    if key in res: continue
    grp, label, extra, shaders = CONFIGS[cfg]
    opts = BASE + extra + ["--glsl-shaders=" + ":".join(f"{SH}/{s}" for s in shaders)]
    r = run("../footage/bocchi.mp4", opts, speed=sp, secs=8.0, start=20)
    if r["gpu_ms"] == 0 or not r["passes"]:  # occluded / not presented, retry once
        time.sleep(1); r = run("../footage/bocchi.mp4", opts, speed=sp, secs=8.0, start=20)
    res[key] = r; json.dump(res, open(OUT, "w"), ensure_ascii=False, indent=1)
    print(f"{key:32s} util={r['gpu_util']}% {r['gpu_ms']:7.2f} ms  drops={r['drops']} delayed={r['delayed']}", flush=True)
    time.sleep(1.0)
print("DONE")
