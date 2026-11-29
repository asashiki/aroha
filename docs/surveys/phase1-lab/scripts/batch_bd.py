import sys, time
from matrix import FRAMES_BD
from render_bd import render
CORE = "ewa_lanczos,bilinear,krig,ravu_zoom,a4k_rs_m,a4k_rs_l,a4k_rs_vl,a4k_rs_ul,a4k_rs_soft_m,chain_m5,chain_m5_rl,chain_m5_softl,chain_tigerest_default,chain_aggressive,ewa_sharp_ar0,ewa_sharp_ar08".split(",")
DEB = "deband_off,deband_m5,deband_default,deband_strong".split(",")
jobs = [(c, f) for f in FRAMES_BD for c in CORE] + [(c, f) for f in ["bd_5cm_night", "bd_5cm_class", "bd_frieren_4k", "bd_bebop_man"] for c in DEB]
t0 = time.time()
for i, (c, f) in enumerate(jobs):
    render(c, f, keep_full=c in ("ewa_lanczos", "chain_m5"))
    print(f"[{i+1}/{len(jobs)}] {time.time()-t0:.0f}s {f}/{c}", flush=True)
print("BDDONE")
